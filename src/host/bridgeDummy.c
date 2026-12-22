// Void driver — dummy: no window and no GPU. voidRun calls init once and then frame
// VOID_DUMMY_FRAMES times (1 when unset) or until voidRequestQuit, over the GPU door's dummy
// backend (src/webgpu/dummy) at the size voidRunConfigured asked for.

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "backend.h"
#include "bridge.h"
#include "viewsExports.h"
#include "../gpu/door.h"
#include "../platform/swapchain.h"
#include "../platform/windowCore.h"

VoidWindow voidWindow;

static int s_reqW = 0;
static int s_reqH = 0;
static int s_sampleCount = 1;
static int s_turn = 0;
static msClosure s_pump;

static int frameCount(void) {
	const char *text = getenv("VOID_DUMMY_FRAMES");
	if (text == NULL || text[0] == '\0') return 1;
	char *end = NULL;
	long count = strtol(text, &end, 10);
	if (*end != '\0' || count < 1 || count > 1000000) {
		voidFail("VOID_DUMMY_FRAMES '%s' is not a frame count from 1 to 1000000", text);
	}
	return (int)count;
}

void voidWindowDoorSetup(void) {
	doorSetup(NULL, NULL, DOOR_PIXEL_FORMAT_RGBA8, DOOR_PIXEL_FORMAT_DEPTH, s_sampleCount);
	if (!doorValid()) voidFail("doorSetup on the dummy backend failed");
}

void voidRunConfigured(int w, int h, int sampleCount, int highDpi, msClosure init, msClosure frame) {
	(void)highDpi;
	if (voidWindow.valid) voidFail("voidRun: this process already runs a Void window");
	if (w <= 0 || h <= 0) voidFail("voidRun: the dummy swapchain needs a positive size, not %dx%d", w, h);
	if (sampleCount != 1 && sampleCount != 4) voidFail("voidRunConfigured: sampleCount %d is not 1 or 4", sampleCount);
	int frames = frameCount();
	voidWindowStart(NULL, NULL, NULL, NULL, w, h);
	voidWindow.valid = true;
	voidDriver = VOID_DRIVER_WINDOW;
	s_reqW = w;
	s_reqH = h;
	s_sampleCount = sampleCount;
	voidCallClosure(init);
	for (int i = 0; i < frames && !voidWindow.quitRequested; i++) {
		voidRestoreContextIfLost(voidWindowDoorSetup);
		voidTurnLoop();
		voidCallClosure(frame);
	}
	if (doorValid()) doorShutdown();
	voidWindowEnd();
}

void voidRequestedSize(int *w, int *h) {
	*w = s_reqW;
	*h = s_reqH;
}

void voidRun(int w, int h, msClosure init, msClosure frame) {
	voidRunConfigured(w, h, 4, 1, init, frame);
}

static bool quarterTurn(void) { return s_turn == 90 || s_turn == 270; }

int32_t voidSwapchainWidth(void) {
	voidDriverFor("beginPass");
	return quarterTurn() ? s_reqH : s_reqW;
}

int32_t voidSwapchainHeight(void) {
	voidDriverFor("beginPass");
	return quarterTurn() ? s_reqW : s_reqH;
}

int32_t voidSwapchainSampleCount(void) { return s_sampleCount; }
int32_t voidSwapchainRotation(void) { return s_turn; }

void voidDummySetSwapchainTurn(int turn) {
	if (turn != 0 && turn != 90 && turn != 180 && turn != 270) voidFail("voidDummySetSwapchainTurn: %d is no quarter turn", turn);
	s_turn = turn;
}
void *voidSwapchainRenderView(void) { return NULL; }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return NULL; }

void voidDriverPresent(void) {}

void voidWindowSetTitle(const char *title) { (void)title; }

void voidWindowSetClipboard(const char *utf8) {
	char *copy = strdup(utf8);
	if (copy == NULL) voidFail("strdup for the clipboard");
	free(voidWindow.clipboard);
	voidWindow.clipboard = copy;
}

const char *voidWindowClipboard(void) { return voidWindow.clipboard ? voidWindow.clipboard : ""; }
void voidWindowSetCursor(int cursor) { voidWindow.mouse.cursor = cursor; }
void voidWindowShowMouse(bool shown) { voidWindow.mouse.shown = shown; }
void voidWindowLockMouse(bool locked) { voidWindow.mouse.locked = locked; }
void voidWindowToggleFullscreen(void) { voidWindow.fullscreen = !voidWindow.fullscreen; }

void voidSetTextInput(int on) { (void)on; }
void voidSetImeRect(int x, int y, int w, int h) {
	(void)x;
	(void)y;
	(void)w;
	(void)h;
}

void voidEmbedSetMessagePump(msClosure pump) { s_pump = pump; }
