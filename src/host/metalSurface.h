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
	// What admits a frame: on iOS the count of presentGate.h; on macOS the request of drawableRequest.h, or NULL
	// when frames do not wait for the display, since they then have to wait for the layer.
	void *gate;
	void *view;
	void *drawable;
	void *msaa;
	void *depth;
	int w, h;
} VoidMetalSurface;

id<MTLDevice> voidMetalDevice(void);
void voidMetalDeviceMake(void);
void voidMetalDoorSetup(int samples);

VoidMetalSurface *voidMetalSurfaceMake(void *layer, int w, int h);
void voidMetalSurfaceSize(VoidMetalSurface *s, int w, int h);

VoidMetalSurface *voidMetalViewsScreen(void);
// Each driver's screen: voidMetalViewsScreen, or on macOS the window while voidRun drives it.
VoidMetalSurface *voidMetalScreen(void);

#endif
