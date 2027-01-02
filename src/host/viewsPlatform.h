#ifndef VOID_SOKOL_VIEWS_PLATFORM_H
#define VOID_SOKOL_VIEWS_PLATFORM_H

#include <stddef.h>

#include "bridge.h"

#ifdef __APPLE__
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *pool);
#endif

static inline void *voidViewsPoolPush(void) {
#ifdef __APPLE__
	return objc_autoreleasePoolPush();
#else
	return NULL;
#endif
}

static inline void voidViewsPoolPop(void *pool) {
#ifdef __APPLE__
	objc_autoreleasePoolPop(pool);
#else
	(void)pool;
#endif
}

void voidPlatformDeviceEnsure(void);
void voidPlatformRunInit(msClosure init);
void *voidPlatformSurfaceCreate(const void *native, int w, int h);
void voidPlatformSurfaceResize(void *surface, int w, int h);
int voidPlatformSurfaceReady(void *surface);
int voidPlatformSurfaceAcquire(void *surface);
int voidPlatformSurfacePresent(void *surface);
void voidPlatformSurfaceDestroy(void *surface);
long long voidPlatformSurfaceNative(void *surface);

void voidDriverPresent(void);

#if defined(__ANDROID__)
#define VOID_ANDROID_SIDE_DECLARE(side) \
	void side##PlatformDeviceEnsure(void); \
	void *side##PlatformSurfaceCreate(const void *native, int w, int h); \
	void side##PlatformSurfaceResize(void *surface, int w, int h); \
	int side##PlatformSurfaceReady(void *surface); \
	int side##PlatformSurfaceAcquire(void *surface); \
	int side##PlatformSurfacePresent(void *surface); \
	void side##PlatformSurfaceDestroy(void *surface); \
	void side##EmbedLoseContext(void); \
	void side##EmbedDetach(void); \
	void side##GfxSetup(void); \
	int32_t side##SwapchainWidth(void); \
	int32_t side##SwapchainHeight(void); \
	int32_t side##SwapchainSampleCount(void); \
	void *side##SwapchainRenderView(void); \
	void *side##SwapchainResolveView(void); \
	void *side##SwapchainDepthStencilView(void); \
	void side##DriverPresent(void);
VOID_ANDROID_SIDE_DECLARE(voidAndroidGles)
VOID_ANDROID_SIDE_DECLARE(voidAndroidVk)

// bridgeAndroidVulkan.c's setup steps: each returns "" or the step that failed with Vulkan's reason.
const char *vulkanAndroidInstanceOpen(void);
const char *vulkanAndroidSurfaceMake(const void *native, uint64_t *surface);
const char *vulkanAndroidAdapterSelect(uint64_t surface);
const char *vulkanAndroidDeviceMake(uint64_t surface, int32_t *doorFormat);
void vulkanAndroidDoorSetup(int32_t doorFormat);
void *vulkanAndroidSurfaceAdopt(uint64_t surface, int w, int h);
void vulkanAndroidClose(void);

// Whether this device's EGL makes a GLES context with bounded buffer reads.
int32_t androidGlesBoundsReads(void);
#endif

#endif
