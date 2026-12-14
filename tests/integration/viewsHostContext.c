// A GLES context current on the thread before Void runs, as GTK 4's GDK leaves its EGL context.
#include <EGL/egl.h>
#include <stddef.h>
#include <stdint.h>
#include "viewsHostContext.h"

static EGLDisplay s_display;
static EGLContext s_context;
static EGLSurface s_surface;

int32_t hostContextMake(void) {
	s_display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
	if (s_display == EGL_NO_DISPLAY || !eglInitialize(s_display, NULL, NULL)) return 0;
	const EGLint configAttribs[] = { EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_NONE };
	EGLConfig config;
	EGLint count = 0;
	if (!eglChooseConfig(s_display, configAttribs, &config, 1, &count) || count == 0) return 0;
	if (!eglBindAPI(EGL_OPENGL_ES_API)) return 0;
	const EGLint contextAttribs[] = { EGL_CONTEXT_MAJOR_VERSION, 3, EGL_NONE };
	s_context = eglCreateContext(s_display, config, EGL_NO_CONTEXT, contextAttribs);
	const EGLint pbufferAttribs[] = { EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE };
	s_surface = eglCreatePbufferSurface(s_display, config, pbufferAttribs);
	if (s_context == EGL_NO_CONTEXT || s_surface == EGL_NO_SURFACE) return 0;
	return eglMakeCurrent(s_display, s_surface, s_surface, s_context) ? 1 : 0;
}

int32_t hostContextIsCurrent(void) {
	return eglQueryAPI() == EGL_OPENGL_ES_API && eglGetCurrentContext() == s_context
		&& eglGetCurrentSurface(EGL_DRAW) == s_surface ? 1 : 0;
}
