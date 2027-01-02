// Void driver — Android (GLES3 via EGL). Host-driven: no sokol_app. The host (RN Fabric
// SurfaceView, or a headless pbuffer view) owns the surface and the render loop and drives the
// views in views.ms. One EGL context is shared by every view; each view has its own EGL window
// surface. The GPU door's GL backend (src/webgpu/gl, OGL_GLES) draws on that context.

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <android/native_window.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "bridge.h"
#include "viewsExports.h"
#include "../gpu/door.h"
#include "../platform/swapchain.h"

static EGLDisplay g_dpy = EGL_NO_DISPLAY;
static EGLContext g_ctx = EGL_NO_CONTEXT;
static EGLConfig g_cfg;

typedef struct {
	const void *window;
	EGLSurface surf;
	int w, h;
	bool gone;
} AndroidSurface;

static bool hasExtension(const char *ext, const char *extensions) {
	if (extensions == NULL) return false;
	const char *start = extensions;
	for (;;) {
		const char *where = strstr(start, ext);
		if (where == NULL) return false;
		const char *terminator = where + strlen(ext);
		if ((where == start || where[-1] == ' ') && (*terminator == ' ' || *terminator == '\0')) return true;
		start = terminator;
	}
}

// The context attribute that asks for bounded buffer reads, EGL_NONE where EGL has none.
static EGLint robustAccess(EGLint major, EGLint minor) {
	if (major > 1 || minor >= 5) return EGL_CONTEXT_OPENGL_ROBUST_ACCESS;
	if (hasExtension("EGL_EXT_create_context_robustness", eglQueryString(g_dpy, EGL_EXTENSIONS))) return EGL_CONTEXT_OPENGL_ROBUST_ACCESS_EXT;
	return EGL_NONE;
}

int32_t androidGlesBoundsReads(void) {
	g_dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
	EGLint major = 0, minor = 0;
	return g_dpy != EGL_NO_DISPLAY && eglInitialize(g_dpy, &major, &minor) && robustAccess(major, minor) != EGL_NONE;
}

static EGLint robustAccessAttrib(EGLint major, EGLint minor) {
	const EGLint attrib = robustAccess(major, minor);
	if (attrib != EGL_NONE) return attrib;
	voidFail("EGL %d.%d without EGL_EXT_create_context_robustness: Void needs bounded buffer reads", major, minor);
	return EGL_NONE;
}

static int egl_boot(void) {
	g_dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
	if (g_dpy == EGL_NO_DISPLAY) return 0;
	EGLint major = 0, minor = 0;
	if (!eglInitialize(g_dpy, &major, &minor)) return 0;
	const int samples = voidViewsSampleCount();
	EGLint cfgAttr[] = {
		EGL_SURFACE_TYPE, EGL_WINDOW_BIT | EGL_PBUFFER_BIT,
		EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
		EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
		EGL_DEPTH_SIZE, voidScreenDepth() ? 24 : 0,
		EGL_SAMPLE_BUFFERS, samples > 1 ? 1 : 0,
		EGL_SAMPLES, samples > 1 ? samples : 0,
		EGL_NONE
	};
	EGLint n = 0;
	if (!eglChooseConfig(g_dpy, cfgAttr, &g_cfg, 1, &n)) return 0;
	if (n < 1) voidFail("EGL has no RGBA8 window and pbuffer config with %d samples", samples);
	eglBindAPI(EGL_OPENGL_ES_API);
	EGLint ctxAttr[] = { EGL_CONTEXT_CLIENT_VERSION, 3, robustAccessAttrib(major, minor), EGL_TRUE, EGL_NONE };
	g_ctx = eglCreateContext(g_dpy, g_cfg, EGL_NO_CONTEXT, ctxAttr);
	return g_ctx != EGL_NO_CONTEXT;
}

// The screen pipelines are made for the depth buffer egl_boot asked the EGL config for.
static void setupDoor(void) {
	doorSetup(NULL, NULL, DOOR_PIXEL_FORMAT_RGBA8,
		voidScreenDepth() ? DOOR_PIXEL_FORMAT_DEPTH : DOOR_PIXEL_FORMAT_NONE, voidViewsSampleCount());
	if (!doorValid()) voidFail("doorSetup on the EGL context failed");
}

static EGLSurface makeSurface(const AndroidSurface *s) {
	if (s->window != NULL) {
		return eglCreateWindowSurface(g_dpy, g_cfg, (EGLNativeWindowType)(uintptr_t)s->window, NULL);
	}
	EGLint pb[] = { EGL_WIDTH, s->w, EGL_HEIGHT, s->h, EGL_NONE };
	return eglCreatePbufferSurface(g_dpy, g_cfg, pb);
}

// Android may take a window back while the app thread is still using it (VoidAppView.surfaceDestroyed
// does not wait). A pbuffer then stands in and the view draws nothing until the host destroys it.
static void standInIfWindowGone(AndroidSurface *s, const char *op) {
	const EGLint error = eglGetError();
	if (s->window == NULL || ANativeWindow_getWidth((ANativeWindow *)s->window) >= 0) {
		voidFail("%s failed for a %dx%d surface: 0x%04x", op, s->w, s->h, error);
	}
	if (s->surf != EGL_NO_SURFACE) eglDestroySurface(g_dpy, s->surf);
	s->window = NULL;
	s->gone = true;
	s->surf = makeSurface(s);
	if (s->surf == EGL_NO_SURFACE) voidFail("EGL could not make a %dx%d pbuffer: 0x%04x", s->w, s->h, eglGetError());
}

static void openSurface(AndroidSurface *s) {
	s->surf = makeSurface(s);
	if (s->surf == EGL_NO_SURFACE) standInIfWindowGone(s, "eglCreateWindowSurface");
}

static void makeCurrent(AndroidSurface *s) {
	if (eglMakeCurrent(g_dpy, s->surf, s->surf, g_ctx)) return;
	standInIfWindowGone(s, "eglMakeCurrent");
	if (!eglMakeCurrent(g_dpy, s->surf, s->surf, g_ctx)) voidFail("eglMakeCurrent failed on a pbuffer: 0x%04x", eglGetError());
}

void voidPlatformDeviceEnsure(void) {
	if (g_ctx != EGL_NO_CONTEXT) return;
	if (!egl_boot()) voidFail("EGL could not make a GLES3 context: 0x%04x", eglGetError());
}

void *voidPlatformSurfaceCreate(const void *native, int w, int h) {
	AndroidSurface *s = (AndroidSurface *)calloc(1, sizeof(AndroidSurface));
	if (!s) voidFail("voidViewCreate: out of memory for an EGL surface");
	s->window = native;
	s->w = w;
	s->h = h;
	openSurface(s);
	if (!doorValid()) {
		makeCurrent(s);
		setupDoor();
	}
	return s;
}

void voidPlatformSurfaceResize(void *surface, int w, int h) {
	AndroidSurface *s = (AndroidSurface *)surface;
	s->w = w;
	s->h = h;
	if (s->window != NULL) return;
	eglMakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, g_ctx);
	eglDestroySurface(g_dpy, s->surf);
	s->surf = makeSurface(s);
	if (s->surf == EGL_NO_SURFACE) voidFail("EGL could not resize a pbuffer to %dx%d: 0x%04x", w, h, eglGetError());
}

// ---- context loss (docs/VOID3D.md, Android lifecycle) ----
//
// eglSwapBuffers fails with EGL_CONTEXT_LOST after a power-management event; every GL object
// is gone. The next frame shuts the door down (its GL deletes go to the lost context, which
// ignores them), makes a new context, remakes every view's surface and sets the door up again,
// which bumps doorContextGeneration: the owners of the old ids drop them without destroying.

// Forces the rebuild on the next frame, to exercise it on a device without a real loss.
void voidEmbedLoseContext(void) { voidLoseContext(); }

static void dropSurface(void *surface) {
	AndroidSurface *s = (AndroidSurface *)surface;
	if (s->surf != EGL_NO_SURFACE) eglDestroySurface(g_dpy, s->surf);
	s->surf = EGL_NO_SURFACE;
}

static void remakeSurface(void *surface) {
	openSurface((AndroidSurface *)surface);
}

static AndroidSurface *s_acquired;

static void rebuildContext(void) {
	eglMakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
	voidViewsEachSurface(dropSurface);
	if (g_ctx != EGL_NO_CONTEXT) eglDestroyContext(g_dpy, g_ctx);
	g_ctx = EGL_NO_CONTEXT;
	if (!egl_boot()) voidFail("EGL could not rebuild the context after a loss: 0x%04x", eglGetError());
	voidViewsEachSurface(remakeSurface);
	makeCurrent(s_acquired);
	setupDoor();
}

int voidPlatformSurfaceReady(void *surface) { (void)surface; return 1; }

int voidPlatformSurfaceAcquire(void *surface) {
	s_acquired = (AndroidSurface *)surface;
	voidRestoreContextIfLost(rebuildContext);
	makeCurrent(s_acquired);
	return !s_acquired->gone;
}

int voidPlatformSurfacePresent(void *surface) {
	AndroidSurface *s = (AndroidSurface *)surface;
	if (eglSwapBuffers(g_dpy, s->surf)) return 1;
	if (eglGetError() == EGL_CONTEXT_LOST) voidLoseContext();
	return 0;
}

void voidPlatformSurfaceDestroy(void *surface) {
	AndroidSurface *s = (AndroidSurface *)surface;
	if (eglGetCurrentSurface(EGL_DRAW) == s->surf) eglMakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, g_ctx);
	dropSurface(s);
	free(s);
}

long long voidPlatformSurfaceNative(void *surface) { (void)surface; return 0; }

// Release the context from the calling thread (render thread teardown) so a future render
// thread can make it current again.
void voidEmbedDetach(void) {
	if (g_dpy != EGL_NO_DISPLAY) {
		eglMakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
	}
}

void voidGfxSetup(void) {
	if (!doorValid()) voidFail("gfxSetup before voidViewCreate made the EGL context");
}

// The screen pass draws into the current view's EGL surface, which is framebuffer 0 on GL and
// has no view objects.
int32_t voidSwapchainWidth(void) { return voidViewsFbWidth(); }
int32_t voidSwapchainHeight(void) { return voidViewsFbHeight(); }
int32_t voidSwapchainSampleCount(void) { return voidViewsSampleCount(); }
void *voidSwapchainRenderView(void) { return NULL; }
void *voidSwapchainResolveView(void) { return NULL; }
void *voidSwapchainDepthStencilView(void) { return NULL; }

void voidDriverPresent(void) { voidViewsPresent(); }

// M2 readback — the surface drawn last (a pbuffer keeps it after present), RGBA8, bottom-up GL order.
void voidAndroidReadPixels(int w, int h, unsigned char *out) {
	glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, out);
}
