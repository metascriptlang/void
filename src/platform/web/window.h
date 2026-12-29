// The browser window, ported from sokol_app.h's emscripten backend (pin 2e75443d): the canvas
// '#canvas' (or Module.canvas), its size and DPI, the requestAnimationFrame loop and the input
// events, over a WebGPU device and surface (VOID_WGPU) or a WebGL2 context (VOID_GLES3).
#ifndef VOID_PLATFORM_WEB_WINDOW_H
#define VOID_PLATFORM_WEB_WINDOW_H

#include <stdbool.h>
#include <stdint.h>
#if defined(VOID_WGPU)
#include <webgpu/webgpu.h>
#endif

#include "../windowCore.h"

typedef struct {
	void (*init)(void);
	void (*frame)(void);
	void (*event)(const VoidAppEvent *e);
	void (*cleanup)(void);
	int sampleCount;
	bool highDpi;
	const char *title;
} VoidWebDesc;

// Returns before init, which runs with the first frame in a task of its own as soon as the page has
// what they wait for: on WebGPU the device and surface, and what voidWebFirstFrameReady asks.
// On WebGL2 the door's setup makes the context.
void voidWebRun(const VoidWebDesc *desc);
// Answers whether what the first frame of a page waits for has arrived, such as the default font
// (holdFirstFrame, host/gpu.wms).
int voidWebFirstFrameReady(void);
// Asks that again between animation frames.
void voidWebStartSoon(void);
int voidWebSampleCount(void);
// Inside the event callback: the browser's default action for this event does not run.
void voidWebConsumeEvent(void);

#if defined(VOID_WGPU)
WGPUDevice voidWebDevice(void);
WGPUTextureFormat voidWebColorFormat(void);
// The frame's screen views. The surface texture is acquired on the first call in a frame and
// released after the frame callback; with one sample the resolve view is NULL.
WGPUTextureView voidWebRenderView(void);
WGPUTextureView voidWebResolveView(void);
// Made on the first call after the window or its size, so an app that asks for no depth holds none.
WGPUTextureView voidWebDepthStencilView(void);
#else
// Makes the canvas's context, which keeps the depth buffer it is made with, unless it has one.
void voidWebMakeContext(bool depth);
#endif

#endif
