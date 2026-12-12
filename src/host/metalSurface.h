// The Metal device and host-view surface shared by the macOS (bridgeEmbed.m) and iOS
// (bridgeIos.m) drivers, and the swapchain the door's screen pass draws into.
#ifndef VOID_SOKOL_METAL_SURFACE_H
#define VOID_SOKOL_METAL_SURFACE_H

#import <Metal/Metal.h>

// A composited window keeps about three frames between acquire and display at 120 Hz: two
// drawables dropped to 40-80 fps (M1, 2026-10-22). wgpu-hal's latency + 1 (surface.rs:344-351).
static const NSUInteger VOID_DRAWABLE_COUNT = 3;

typedef struct {
	void *layer;
	// iOS only: macOS lets nextDrawable hold the frame back, as wgpu-hal and sokol_app do
	// (the person, 2026-12-13; .inbox/void/2026-10-23-metal-display-link-under-frame-admission.md).
	void *gate;
	void *view;
	void *drawable;
	void *msaa;
	int w, h;
} VoidMetalSurface;

id<MTLDevice> voidMetalDevice(void);
void voidMetalDeviceMake(void);
void voidMetalDoorSetup(int samples);

VoidMetalSurface *voidMetalSurfaceMake(void *layer, int w, int h);
void voidMetalSurfaceSize(VoidMetalSurface *s, int w, int h);

VoidMetalSurface *voidMetalViewsScreen(void);
// Each driver's screen: voidMetalViewsScreen, or on macOS the window while voidRun drives it.
const VoidMetalSurface *voidMetalScreen(void);

#endif
