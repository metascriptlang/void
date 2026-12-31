// Void driver — the macOS window of a CPU build (-d:voidCpu): voidRun over src/platform/macos/window.m,
// each picture copied into an IOSurface that the view's layer shows. No host views.

#import <Cocoa/Cocoa.h>
#import <IOSurface/IOSurfaceObjC.h>
#import <QuartzCore/QuartzCore.h>

#include "appWindow.h"
#include "bridge.h"
#include "cpuScreen.h"
#include "../platform/macos/window.h"
#include "../platform/swapchain.h"

// One on the screen, one on its way there, one to write.
enum { SURFACES = 3 };

static IOSurface *s_surfaces[SURFACES];
static int s_next;
static msClosure s_init;
static msClosure s_frame;
static int s_reqW = 0;
static int s_reqH = 0;
static bool s_committed;

static CALayer *layer(void) { return ((__bridge NSView *)voidMacosView()).layer; }

static IOSurface *surfaceToWrite(NSInteger width, NSInteger height) {
	for (int tried = 0; tried < SURFACES; tried++) {
		const int at = (s_next + tried) % SURFACES;
		IOSurface *held = s_surfaces[at];
		const bool fits = held != nil && held.width == width && held.height == height;
		if (fits && held.inUse) continue;
		if (!fits) {
			s_surfaces[at] = [[IOSurface alloc] initWithProperties:@{
				IOSurfacePropertyKeyWidth: @(width),
				IOSurfacePropertyKeyHeight: @(height),
				IOSurfacePropertyKeyBytesPerElement: @4,
				IOSurfacePropertyKeyPixelFormat: @((uint32_t)'BGRA'),
			}];
			if (s_surfaces[at] == nil) voidFail("IOSurface for a window of %dx%d", (int)width, (int)height);
		}
		s_next = (at + 1) % SURFACES;
		return s_surfaces[at];
	}
	return nil;
}

static void present(void) {
	if (voidCpuScreenWidth() == 0) return;
	IOSurface *surface = surfaceToWrite(voidCpuScreenWidth(), voidCpuScreenHeight());
	// The window server still shows all of them: this picture gives way to the next.
	if (surface == nil) return;
	[surface lockWithOptions:0 seed:NULL];
	voidCpuCopyScreen(surface.baseAddress, (size_t)surface.bytesPerRow);
	[surface unlockWithOptions:0 seed:NULL];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	layer().contents = surface;
	[CATransaction commit];
}

static void tick(void) {
	voidRestoreContextIfLost(voidWindowDoorSetup);
	s_committed = false;
	const int64_t started = voidFrameWorkStart();
	voidTurnLoop();
	voidCallClosure(s_frame);
	if (s_committed) {
		present();
		voidFrameWorkEnd(started);
	}
}

static void windowInit(void) {
	NSView *view = (__bridge NSView *)voidMacosView();
	view.wantsLayer = YES;
	view.layer = [CALayer layer];
	view.layer.opaque = YES;
	view.layer.contentsScale = (CGFloat)voidWindowDpiScale();
	voidCallClosure(s_init);
}

static void windowCleanup(void) { doorShutdown(); }

void voidRequestedSize(int *w, int *h) { *w = s_reqW; *h = s_reqH; }

void voidRunConfigured(int w, int h, int sampleCount, int highDpi, msClosure init, msClosure frame) {
	if (voidDriver != VOID_DRIVER_NONE) voidFail("voidRun: this process already runs a Void window");
	if (sampleCount != 1) {
		voidFail("voidRunConfigured: the macOS window driver renders at 1 sample, not %d", sampleCount);
	}
	voidDriver = VOID_DRIVER_WINDOW;
	s_init = init;
	s_frame = frame;
	s_reqW = w;
	s_reqH = h;
	VoidMacosDesc d = {0};
	d.init = windowInit;
	d.frame = tick;
	d.event = voidAppWindowEvent;
	d.text = voidAppTextDeliver;
	d.cleanup = windowCleanup;
	d.width = w;
	d.height = h;
	d.highDpi = highDpi != 0;
	d.title = voidWindowTitle();
	voidMacosRun(&d);
}

void voidRun(int w, int h, msClosure init, msClosure frame) {
	voidRunConfigured(w, h, 1, 1, init, frame);
}

void voidWindowDoorSetup(void) { voidCpuDoorSetup(); }

void voidSetTextInput(int on) { voidMacosSetTextInput(on != 0); }
void voidSetStatusBar(int hidden, int style) { (void)hidden; (void)style; }
void voidSetImeRect(int x, int y, int w, int h) { voidMacosSetImeRect(x, y, w, h); }

void voidDriverPresent(void) { s_committed = true; }

int32_t voidSwapchainWidth(void) { return voidWindowWidth(); }
int32_t voidSwapchainHeight(void) { return voidWindowHeight(); }
int32_t voidSwapchainSampleCount(void) { return 1; }
void *voidSwapchainRenderView(void) { return NULL; }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return NULL; }
