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
#if defined(VOID_WATCH)
#include "appWindow.h"
#include "../platform/watchos/watchProducer.h"
#endif
#if defined(VOID_WATCH_METAL)
#include "../platform/watchos/metalScreen.h"
#endif
#if defined(VOID_SCENEKIT)
#include "../webgpu/scenekit/scene.h"
#endif

VoidWindow voidWindow;

static int s_reqW = 0;
static int s_reqH = 0;
static int s_sampleCount = 1;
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
#if defined(VOID_WATCH_METAL)
	voidWatchMetalSetup(s_reqW, s_reqH);
#else
	doorSetup(NULL, NULL, DOOR_PIXEL_FORMAT_RGBA8, DOOR_PIXEL_FORMAT_DEPTH, s_sampleCount);
	if (!doorValid()) voidFail("doorSetup on the dummy backend failed");
#endif
}

#if defined(VOID_WATCH)
static msClosure s_init;
static msClosure s_frame;
static bool s_given = false;

// The SwiftUI shell owns the process and the frame clock, so the program only leaves its closures:
// voidWatchInit and voidWatchFrame call them.
void voidRunConfigured(int w, int h, int sampleCount, int highDpi, msClosure init, msClosure frame) {
	(void)w;
	(void)h;
	(void)sampleCount;
	(void)highDpi;
	if (s_given) voidFail("voidRun: this process already runs a Void window");
	s_given = true;
	s_init = init;
	s_frame = frame;
}
#else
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
#endif

void voidRequestedSize(int *w, int *h) {
	*w = s_reqW;
	*h = s_reqH;
}

void voidRun(int w, int h, msClosure init, msClosure frame) {
	voidRunConfigured(w, h, 4, 1, init, frame);
}

static bool s_noImage = false;
void voidDummyNoImage(int32_t on) { s_noImage = on != 0; }

int32_t voidSwapchainWidth(void) {
	voidDriverFor("beginPass");
	return s_noImage ? 0 : s_reqW;
}

int32_t voidSwapchainHeight(void) {
	voidDriverFor("beginPass");
	return s_noImage ? 0 : s_reqH;
}

int32_t voidSwapchainSampleCount(void) { return s_sampleCount; }
#if !defined(VOID_WATCH_METAL)
void *voidSwapchainRenderView(void) { return NULL; }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return NULL; }
#endif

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
void voidSetStatusBar(int hidden, int style) { (void)hidden; (void)style; }
void voidSetImeRect(int x, int y, int w, int h) {
	(void)x;
	(void)y;
	(void)w;
	(void)h;
}

void voidEmbedSetMessagePump(msClosure pump) { s_pump = pump; }

#if defined(VOID_WATCH)
// A scroll event counts wheel notches, and Neon scrolls 120 points for one
// (src/platform/void/host.ms WHEEL_NOTCH_POINTS), so a crown moves a list by the points it reports.
#define WHEEL_NOTCH_POINTS 120.0f

static uint8_t *s_shown = NULL;
static uint8_t *s_drawn = NULL;

static size_t screenBytes(void) { return (size_t)s_reqW * (size_t)s_reqH * 4; }

void voidWatchInit(int32_t widthPx, int32_t heightPx, float scale) {
	if (!s_given) voidFail("voidWatchInit before the program called voidRun");
	if (widthPx <= 0 || heightPx <= 0) voidFail("voidWatchInit: a screen of %dx%d", widthPx, heightPx);
	s_reqW = widthPx;
	s_reqH = heightPx;
	voidWindowStart(NULL, NULL, voidAppWindowEvent, NULL, widthPx, heightPx);
	voidWindow.dpiScale = scale;
	// The crown points at nothing, so its scroll lands in the middle of the screen.
	voidWindow.mouse.x = (float)widthPx * 0.5f;
	voidWindow.mouse.y = (float)heightPx * 0.5f;
	voidWindow.valid = true;
	voidDriver = VOID_DRIVER_WINDOW;
	s_shown = calloc(1, screenBytes());
	s_drawn = calloc(1, screenBytes());
	if (s_shown == NULL || s_drawn == NULL) voidFail("calloc for a screen of %dx%d", widthPx, heightPx);
	voidCallClosure(s_init);
	voidWindow.initCalled = true;
}

bool voidWatchFrame(double timeSeconds) {
	(void)timeSeconds;
	voidTurnLoop();
	voidCallClosure(s_frame);
	voidWindow.frameCount++;
#if defined(VOID_SCENEKIT)
	voidSceneClose();
	return true;
#else
	if (doorReadScreen(s_drawn, (int64_t)screenBytes()) == 0) voidFail("voidWatchFrame: the screen cannot be read");
	if (memcmp(s_drawn, s_shown, screenBytes()) == 0) return false;
	uint8_t *last = s_shown;
	s_shown = s_drawn;
	s_drawn = last;
	return true;
#endif
}

#if defined(VOID_SCENEKIT)
void *voidWatchScene(void) { return voidSceneObject(); }
void *voidWatchSceneEye(void) { return voidSceneEye(); }
#else
void *voidWatchScene(void) { return NULL; }
void *voidWatchSceneEye(void) { return NULL; }
#endif

const uint8_t *voidWatchPixels(void) { return s_shown; }
int32_t voidWatchStrideBytes(void) { return s_reqW * 4; }

void voidWatchPointer(VoidWatchPointerPhase phase, float xPx, float yPx) {
	if (!voidWindowEventsEnabled()) return;
	voidWindowInitEvent(phase == VOID_WATCH_POINTER_DOWN ? VOID_EVENT_TOUCHES_BEGAN :
		phase == VOID_WATCH_POINTER_MOVE ? VOID_EVENT_TOUCHES_MOVED :
		phase == VOID_WATCH_POINTER_UP ? VOID_EVENT_TOUCHES_ENDED : VOID_EVENT_TOUCHES_CANCELLED);
	voidWindow.event.touchCount = 1;
	voidWindow.event.touches[0].x = xPx;
	voidWindow.event.touches[0].y = yPx;
	voidWindow.event.touches[0].changed = true;
	voidWindowCallEvent();
}

void voidWatchSafeArea(float topPx, float leftPx, float bottomPx, float rightPx) {
	voidAppSetSafeArea(topPx, leftPx, bottomPx, rightPx);
}

void voidWatchCrown(float delta) {
	if (!voidWindowEventsEnabled()) return;
	voidWindowInitEvent(VOID_EVENT_MOUSE_SCROLL);
	voidWindow.event.scrollY = delta / WHEEL_NOTCH_POINTS;
	voidWindowCallEvent();
}
#endif
