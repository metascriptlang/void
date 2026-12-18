// Void bridge — the desktop driver state, the frame sequence and the two resource helpers every
// driver shares, over the GPU door (src/gpu/door.h). The driver (bridgeWin.c, bridgeIos.m,
// bridgeAndroid.c) owns the device and the swapchain.

#include "backend.h"
#include "bridge.h"
#include "viewsExports.h"
#include "appWindow.h"
#include "../gpu/door.h"
#include "../platform/clock.h"
#if defined(_WIN32) && !defined(VOID_DUMMY)
#include "windowSurface.h"
#endif
#if !defined(VOID_ANDROID_APP) && !defined(VOID_IOS_APP)
#include "../platform/windowCore.h"
#endif

#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

void voidFail(const char *fmt, ...) {
	va_list args;
	va_start(args, fmt);
	fprintf(stderr, "void: ");
	vfprintf(stderr, fmt, args);
	fprintf(stderr, "\n");
	va_end(args);
	fflush(stderr);
	abort();
}

// --- Resource creation (door ids, 0 = invalid) ---

uint32_t voidMakeImage(const void *rgba, int w, int h) {
	static const uint8_t white[4] = {255, 255, 255, 255};
	if (rgba == NULL || w <= 0 || h <= 0) { rgba = white; w = 1; h = 1; }
	return doorMakeTexture(w, h, DOOR_PIXEL_FORMAT_RGBA8, (const uint8_t *)rgba, (int64_t)w * h * 4);
}

uint32_t voidMakeView(uint32_t image) {
	return doorMakeTextureView(image);
}

static double s_frameWorkMs = -1.0;

int64_t voidFrameWorkStart(void) { return voidPlatformClockNow(); }
void voidFrameWorkEnd(int64_t started) { s_frameWorkMs = (double)(voidPlatformClockNow() - started) / 1e6; }
double voidFrameWorkMs(void) { return s_frameWorkMs; }

// --- Driver ---

#if !defined(VOID_ANDROID_APP) && !defined(VOID_IOS_APP)
#if !defined(VOID_HOST_VIEWS)
#define voidViewsFbWidth() 0
#define voidViewsFbHeight() 0
#define voidViewsDpiScale() 0.0f
#endif

VoidDriver voidDriver = VOID_DRIVER_NONE;

VoidDriver voidDriverFor(const char *op) {
	if (voidDriver == VOID_DRIVER_NONE) voidFail("%s before voidRun or voidViewCreate chose a driver", op);
	if (voidDriver == VOID_DRIVER_WINDOW && !voidWindowValid()) {
		voidFail("%s: the window does not exist; call it from the event handler or after init", op);
	}
	return voidDriver;
}

void voidGfxSetup(void) {
	if (voidDriverFor("gfxSetup") == VOID_DRIVER_WINDOW) voidWindowDoorSetup();
}

int voidFbWidth(void) { return voidDriverFor("fbWidth") == VOID_DRIVER_WINDOW ? voidWindowWidth() : voidViewsFbWidth(); }
int voidFbHeight(void) { return voidDriverFor("fbHeight") == VOID_DRIVER_WINDOW ? voidWindowHeight() : voidViewsFbHeight(); }
float voidDpiScale(void) { return voidDriverFor("dpiScale") == VOID_DRIVER_WINDOW ? voidWindowDpiScale() : voidViewsDpiScale(); }
float voidDisplayRate(void) { return voidDriverFor("displayRate") == VOID_DRIVER_WINDOW ? voidWindowDisplayRate() : 0.0f; }

int voidKeyDown(int keycode) {
	return voidDriver == VOID_DRIVER_WINDOW && voidKeysHeldDown(&voidWindow.keysHeld, keycode);
}
#endif

// --- Context loss ---

static bool s_contextLost;

void voidLoseContext(void) { s_contextLost = true; }

void voidRestoreContextIfLost(void (*setup)(void)) {
	if (!s_contextLost) return;
#if defined(_WIN32) && !defined(VOID_DUMMY)
	if (voidDriver == VOID_DRIVER_WINDOW) voidWindowSurfaceDestroy();
#endif
	doorShutdown();
	setup();
	s_contextLost = false;
}

// --- Frame sequence ---

void voidBeginPass(float r, float g, float b, float a) {
	doorBeginScreenPass(r, g, b, a);
}
