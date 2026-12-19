// Void driver — Android on the Vulkan backend. Host-driven like bridgeAndroid.c: the host owns
// each view's ANativeWindow and the render loop and drives the views in views.ms. Every view is a
// Vulkan surface with its own swapchain (src/webgpu/vulkan/window.ms). The device is made against
// the first view's surface, and the door draws in the colour format that surface lists first.

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "bridge.h"
#include "viewsExports.h"
#include "../gpu/door.h"
#include "../platform/swapchain.h"
#include "../webgpu/vulkan/vulkan.h"

void voidVulkanSurfaceOpen(uint64_t surface);
int32_t voidVulkanSurfaceAwait(uint64_t surface, int32_t width, int32_t height);
void voidVulkanSurfacePresent(uint64_t surface);
uint64_t voidVulkanSurfaceView(uint64_t surface);
int32_t voidVulkanSurfaceWidth(uint64_t surface);
int32_t voidVulkanSurfaceHeight(uint64_t surface);
int32_t voidVulkanSurfaceRotation(uint64_t surface);
void voidVulkanSurfaceClose(uint64_t surface);

static const int32_t FORMAT_RGBA8_UNORM = 37;
static const int32_t FORMAT_BGRA8_UNORM = 44;
static const uint32_t COLOR_SPACE_SRGB_NONLINEAR = 0;

typedef struct {
	uint64_t surface;
	int w, h;
} AndroidVulkanSurface;

static int s_instanceMade;
static char s_failure[640];

static const char *failed(const char *call, int32_t code) {
	snprintf(s_failure, sizeof s_failure, "%s failed with %d: %s", call, code, vulkanError());
	return s_failure;
}

static void fatal(const char *failure) {
	if (failure[0] != 0) voidFail("%s", failure);
}

const char *vulkanAndroidInstanceOpen(void) {
	if (s_instanceMade) return "";
	int32_t code = vulkanLoaderOpen();
	if (code != VULKAN_OK) return failed("vulkanLoaderOpen", code);
	code = vulkanInstanceCreate();
	if (code != VULKAN_OK) return failed("vulkanInstanceCreate", code);
	s_instanceMade = 1;
	return "";
}

const char *vulkanAndroidSurfaceMake(const void *native, uint64_t *surface) {
	int32_t code = vulkanSurfaceCreateAndroid((void *)native, surface);
	return code != VULKAN_OK ? failed("vulkanSurfaceCreateAndroid", code) : "";
}

const char *vulkanAndroidAdapterSelect(uint64_t surface) {
	int32_t code = vulkanAdapterSelect(VULKAN_POWER_HIGH, surface);
	return code != VULKAN_OK ? failed("vulkanAdapterSelect", code) : "";
}

const char *vulkanAndroidDeviceMake(uint64_t surface, int32_t *doorFormat) {
	int32_t code = vulkanDeviceCreate();
	if (code != VULKAN_OK) return failed("vulkanDeviceCreate", code);
	code = vulkanSurfaceQuery(surface);
	if (code != VULKAN_OK) return failed("vulkanSurfaceQuery", code);
	for (int32_t i = 0; i < vulkanSurfaceFormatCount(surface); i++) {
		int32_t format = 0;
		uint32_t colorSpace = 0;
		code = vulkanSurfaceFormat(surface, i, &format, &colorSpace);
		if (code != VULKAN_OK) return failed("vulkanSurfaceFormat", code);
		if (colorSpace != COLOR_SPACE_SRGB_NONLINEAR) continue;
		if (format == FORMAT_RGBA8_UNORM) { *doorFormat = DOOR_PIXEL_FORMAT_RGBA8; return ""; }
		if (format == FORMAT_BGRA8_UNORM) { *doorFormat = DOOR_PIXEL_FORMAT_BGRA8; return ""; }
	}
	return "the first view's Vulkan surface lists neither RGBA8 nor BGRA8 unorm in the sRGB-nonlinear colour space";
}

void vulkanAndroidDoorSetup(int32_t doorFormat) {
	doorSetup(NULL, NULL, doorFormat, DOOR_PIXEL_FORMAT_DEPTH, voidViewsSampleCount());
	if (!doorValid()) voidFail("doorSetup on the Vulkan device failed");
}

void vulkanAndroidClose(void) {
	vulkanShutdown();
	s_instanceMade = 0;
}

void *vulkanAndroidSurfaceAdopt(uint64_t surface, int w, int h) {
	AndroidVulkanSurface *s = (AndroidVulkanSurface *)calloc(1, sizeof(AndroidVulkanSurface));
	if (!s) voidFail("voidViewCreate: out of memory for a Vulkan surface");
	s->surface = surface;
	s->w = w;
	s->h = h;
	voidVulkanSurfaceOpen(surface);
	return s;
}

void voidPlatformDeviceEnsure(void) { fatal(vulkanAndroidInstanceOpen()); }

void *voidPlatformSurfaceCreate(const void *native, int w, int h) {
	if (native == NULL) {
		voidFail("voidViewCreate: a view without an ANativeWindow is an EGL pbuffer, which the Vulkan build has no counterpart for");
	}
	uint64_t surface = 0;
	fatal(vulkanAndroidSurfaceMake(native, &surface));
	if (!doorValid()) {
		int32_t format = 0;
		fatal(vulkanAndroidAdapterSelect(surface));
		fatal(vulkanAndroidDeviceMake(surface, &format));
		vulkanAndroidDoorSetup(format);
	}
	return vulkanAndroidSurfaceAdopt(surface, w, h);
}

void voidPlatformSurfaceResize(void *surface, int w, int h) {
	AndroidVulkanSurface *s = (AndroidVulkanSurface *)surface;
	s->w = w;
	s->h = h;
}

int voidPlatformSurfaceReady(void *surface) { (void)surface; return 1; }

int voidPlatformSurfaceAcquire(void *surface) {
	AndroidVulkanSurface *s = (AndroidVulkanSurface *)surface;
	return voidVulkanSurfaceAwait(s->surface, s->w, s->h) != 0;
}

void voidPlatformSurfacePresent(void *surface) { voidVulkanSurfacePresent(((AndroidVulkanSurface *)surface)->surface); }

void voidPlatformSurfaceDestroy(void *surface) {
	AndroidVulkanSurface *s = (AndroidVulkanSurface *)surface;
	voidVulkanSurfaceClose(s->surface);
	free(s);
}

#if !defined(VOID_ANDROID_SIDE)
long long voidPlatformSurfaceNative(void *surface) { (void)surface; return 0; }
#endif

void voidEmbedLoseContext(void) {
	voidFail("voidEmbedLoseContext: a Vulkan device has no context to lose, and recovering a lost device is not built");
}

void voidEmbedDetach(void) {}

void voidGfxSetup(void) {
	if (!doorValid()) voidFail("gfxSetup before voidViewCreate made the Vulkan device");
}

static uint64_t currentSurface(void) { return ((AndroidVulkanSurface *)voidViewsCurrentSurface())->surface; }

int32_t voidSwapchainWidth(void) { return voidVulkanSurfaceWidth(currentSurface()); }
int32_t voidSwapchainHeight(void) { return voidVulkanSurfaceHeight(currentSurface()); }
int32_t voidSwapchainSampleCount(void) { return voidViewsSampleCount(); }
int32_t voidSwapchainRotation(void) { return voidVulkanSurfaceRotation(currentSurface()); }
void *voidSwapchainRenderView(void) { return (void *)(uintptr_t)voidVulkanSurfaceView(currentSurface()); }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return NULL; }

void voidDriverPresent(void) { voidViewsPresent(); }
