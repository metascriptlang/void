// The screens of a watch program drawn with Metal, which the watchOS SDK does not declare: a texture
// takes the swapchain's place. voidWatchFrame reads the window's back for SwiftUI; a host view
// (views.ms) hands each finished frame on as an image over the memory the GPU copied it into.

#import <Metal/Metal.h>

#include "../../gpu/door.h"
#include "../../host/bridge.h"
#include "../../host/viewsExports.h"
#include "../../webgpu/metal/metal.h"
#include "../swapchain.h"
#include "metalScreen.h"

#if !__has_feature(objc_arc)
#error "metalScreen.m is written for ARC"
#endif

static id<MTLDevice> s_device;
static id<MTLTexture> s_color;
static id<MTLTexture> s_depth;

static id<MTLTexture> makeTarget(MTLPixelFormat format, int width, int height) {
	MTLTextureDescriptor *desc = [MTLTextureDescriptor
		texture2DDescriptorWithPixelFormat:format
		width:(NSUInteger)width height:(NSUInteger)height mipmapped:NO];
	desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
	desc.storageMode = MTLStorageModePrivate;
	id<MTLTexture> texture = [s_device newTextureWithDescriptor:desc];
	if (!texture) voidFail("the Metal device could not make a %dx%d screen", width, height);
	return texture;
}

static void setupDoor(int depth) {
	s_device = MTLCreateSystemDefaultDevice();
	if (!s_device) voidFail("MTLCreateSystemDefaultDevice returned nil");
	doorSetup((__bridge void *)s_device, NULL, DOOR_PIXEL_FORMAT_RGBA8, depth ? DOOR_PIXEL_FORMAT_DEPTH : DOOR_PIXEL_FORMAT_NONE, 1);
	if (!doorValid()) voidFail("doorSetup on the Metal device failed");
}

void voidWatchMetalSetup(int width, int height) {
	setupDoor(1);
	s_color = makeTarget(MTLPixelFormatRGBA8Unorm, width, height);
	s_depth = makeTarget(MTLPixelFormatDepth32Float, width, height);
}

// One picture on the screen, one on its way to it and one being drawn.
enum { PICTURES = 3 };

@interface VoidWatchSurface : NSObject {
@public
	VoidWatchView view;
	id<MTLTexture> color, depth;
	NSMutableArray<id<MTLBuffer>> *idle;
	int made, w, h;
	BOOL closed;
}
@end

@implementation VoidWatchSurface
- (void)give:(id<MTLBuffer>)picture {
	if (picture.length == (NSUInteger)w * (NSUInteger)h * 4) [idle addObject:picture];
}
@end

typedef struct {
	const void *surface, *picture;
} Lent;

static void giveBack(void *info, const void *data, size_t size) {
	(void)data;
	(void)size;
	Lent *lent = info;
	VoidWatchSurface *surface = CFBridgingRelease(lent->surface);
	id<MTLBuffer> picture = CFBridgingRelease(lent->picture);
	free(lent);
	dispatch_async(dispatch_get_main_queue(), ^{ [surface give:picture]; });
}

static void show(VoidWatchSurface *surface, id<MTLBuffer> picture, size_t w, size_t h) {
	Lent *lent = malloc(sizeof *lent);
	if (!lent) voidFail("malloc for a frame of %zux%zu", w, h);
	*lent = (Lent){ CFBridgingRetain(surface), CFBridgingRetain(picture) };
	CGDataProviderRef pixels = CGDataProviderCreateWithData(lent, picture.contents, w * h * 4, giveBack);
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGImageRef image = CGImageCreate(w, h, 8, 32, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast, pixels, NULL, false, kCGRenderingIntentDefault);
	CGColorSpaceRelease(space);
	CGDataProviderRelease(pixels);
	if (!surface->closed) surface->view.show(surface->view.context, image);
	CGImageRelease(image);
}

static VoidWatchSurface *as(void *surface) { return (__bridge VoidWatchSurface *)surface; }
static VoidWatchSurface *current(void) { return as(voidViewsCurrentSurface()); }

void voidPlatformDeviceEnsure(void) {
	if (voidDriver == VOID_DRIVER_WINDOW) voidFail("voidViewCreate: this process already runs a window through voidRun");
	if (voidDriver == VOID_DRIVER_VIEWS) return;
	if (voidViewsSampleCount() != 1) voidFail("a watch view renders at 1 sample, not %d", voidViewsSampleCount());
	setupDoor(voidScreenDepth());
	voidDriver = VOID_DRIVER_VIEWS;
}

void voidPlatformRunInit(msClosure init) { voidCallClosure(init); }

void voidPlatformSurfaceResize(void *surface, int w, int h) {
	VoidWatchSurface *s = as(surface);
	s->w = w;
	s->h = h;
	s->made = 0;
	s->idle = [NSMutableArray array];
	s->color = makeTarget(MTLPixelFormatRGBA8Unorm, w, h);
	s->depth = voidScreenDepth() ? makeTarget(MTLPixelFormatDepth32Float, w, h) : nil;
}

void *voidPlatformSurfaceCreate(const void *native, int w, int h) {
	if (native == NULL) voidFail("voidViewCreate on a watch needs a VoidWatchView");
	VoidWatchSurface *s = [VoidWatchSurface new];
	s->view = *(const VoidWatchView *)native;
	void *surface = (void *)CFBridgingRetain(s);
	voidPlatformSurfaceResize(surface, w, h);
	return surface;
}

int voidPlatformSurfaceReady(void *surface) { return as(surface)->idle.count > 0 || as(surface)->made < PICTURES; }
int voidPlatformSurfaceAcquire(void *surface) { return voidPlatformSurfaceReady(surface); }

// Behind the frame on its own queue, so the copy reads what the frame drew.
int voidPlatformSurfacePresent(void *surface) {
	VoidWatchSurface *s = as(surface);
	const NSUInteger w = (NSUInteger)s->w, h = (NSUInteger)s->h;
	id<MTLBuffer> picture = s->idle.lastObject;
	if (picture) [s->idle removeLastObject];
	else {
		s->made++;
		picture = [s_device newBufferWithLength:w * h * 4 options:MTLResourceStorageModeShared];
	}
	id<MTLCommandBuffer> copy = [(__bridge id<MTLCommandQueue>)mtlSubmittedQueue() commandBuffer];
	id<MTLBlitCommandEncoder> blit = [copy blitCommandEncoder];
	[blit copyFromTexture:s->color sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1)
		toBuffer:picture destinationOffset:0 destinationBytesPerRow:w * 4 destinationBytesPerImage:w * h * 4];
	[blit endEncoding];
	[copy addCompletedHandler:^(id<MTLCommandBuffer> done) {
		(void)done;
		dispatch_async(dispatch_get_main_queue(), ^{ show(s, picture, w, h); });
	}];
	[copy commit];
	return 1;
}

void voidPlatformSurfaceDestroy(void *surface) {
	as(surface)->closed = YES;
	CFRelease(surface);
}
long long voidPlatformSurfaceNative(void *surface) { (void)surface; return 0; }

int32_t voidWatchViewWidth(void) { return current()->w; }
int32_t voidWatchViewHeight(void) { return current()->h; }

static BOOL inView(void) { return voidDriver == VOID_DRIVER_VIEWS; }
void *voidSwapchainRenderView(void) { return (__bridge void *)(inView() ? current()->color : s_color); }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return (__bridge void *)(inView() ? current()->depth : s_depth); }
