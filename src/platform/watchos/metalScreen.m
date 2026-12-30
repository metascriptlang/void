// The screen of a watch program drawn with Metal, which the watchOS SDK does not declare: a texture
// this file owns takes the swapchain's place, and voidWatchFrame reads it back for SwiftUI.

#import <Metal/Metal.h>

#include "../../gpu/door.h"
#include "../../host/bridge.h"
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

void voidWatchMetalSetup(int width, int height) {
	s_device = MTLCreateSystemDefaultDevice();
	if (!s_device) voidFail("MTLCreateSystemDefaultDevice returned nil");
	s_color = makeTarget(MTLPixelFormatRGBA8Unorm, width, height);
	s_depth = makeTarget(MTLPixelFormatDepth32Float, width, height);
	doorSetup((__bridge void *)s_device, NULL, DOOR_PIXEL_FORMAT_RGBA8, DOOR_PIXEL_FORMAT_DEPTH, 1);
	if (!doorValid()) voidFail("doorSetup on the Metal device failed");
}

void *voidSwapchainRenderView(void) { return (__bridge void *)s_color; }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return (__bridge void *)s_depth; }
