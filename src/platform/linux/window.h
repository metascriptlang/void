// The X11 window with its GL context, ported from sokol_app.h's Linux backend (pin 2e75443d):
// GL core 4.3 over GLX, or over EGL with VOID_FORCE_EGL; GLES 3.1 over EGL with VOID_GLES3.
// RGBA8 (GLX) or RGB8 (EGL) with depth 24, swap interval 1.
// VOID_CPU_WINDOW has no GL and shows an XImage.
// The caller draws into framebuffer 0 and presents with voidLinuxSwapBuffers.
#ifndef VOID_PLATFORM_LINUX_WINDOW_H
#define VOID_PLATFORM_LINUX_WINDOW_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "../windowCore.h"

typedef struct {
	void (*init)(void);
	void (*frame)(void);
	void (*event)(const VoidAppEvent *e);
	void (*cleanup)(void);
	int width;
	int height;
	int sampleCount;
	const char *title;
} VoidLinuxDesc;

void voidLinuxRun(const VoidLinuxDesc *desc);
#if defined(VOID_CPU_WINDOW)
// A window without GL: the next picture's B, G, R, x rows, `stride` bytes apart, to fill and then show.
uint8_t *voidLinuxImage(int width, int height, size_t *stride);
void voidLinuxShowImage(void);
#else
void voidLinuxSwapBuffers(void);
#endif

// Host views (src/host/bridgeLinux.c): one GL core context on Void's own X11 connection, current
// on one drawable per view. `parent` is the host's X11 window, or 0 for a windowless pbuffer.
typedef struct {
	unsigned long drawable;
	unsigned long child;
	unsigned long colormap;
	int w, h;
} VoidLinuxView;

void voidLinuxViewsStart(int sampleCount, int depth);
void voidLinuxViewInit(VoidLinuxView *v, unsigned long parent, int w, int h);
void voidLinuxViewResize(VoidLinuxView *v, int w, int h);
void voidLinuxViewMakeCurrent(const VoidLinuxView *v);
void voidLinuxViewSwap(const VoidLinuxView *v);
void voidLinuxViewRelease(VoidLinuxView *v);
// Void's GL work runs between UseBegin and UseEnd; the view a later Begin draws into is the one
// bound last, or the windowless pbuffer when NULL.
void voidLinuxUseBegin(void);
void voidLinuxUseEnd(void);
void voidLinuxViewBind(VoidLinuxView *v);

#endif
