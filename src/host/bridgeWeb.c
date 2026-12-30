#include <emscripten.h>
#include <emscripten/html5.h>
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#if defined(VOID_WGPU)
#include <webgpu/webgpu.h>
#else
#include <emscripten/html5_webgl.h>
#endif

#include "backend.h"
#include "bridge.h"
#include "viewsExports.h"
#include "appWindow.h"
#include "../gpu/door.h"
#include "../platform/swapchain.h"
#include "../platform/web/imeInput.h"
#include "../platform/web/window.h"

static void setupViewsGfx(void);

static void restoreDoor(void) {
	if (voidDriver == VOID_DRIVER_WINDOW) voidWindowDoorSetup();
	else setupViewsGfx();
}

static msClosure s_init;
static msClosure s_frame;

EM_JS_DEPS(voidWebIme, "$withStackSave,$stringToUTF8OnStack");

EMSCRIPTEN_KEEPALIVE void voidWebImeText(int type, const char *utf8, int cursor) {
	voidAppTextDeliver(type, utf8, cursor);
}

// The browser composes only into a focused editable element, so a hidden textarea beside the
// canvas takes the composition. Typing outside a composition still arrives as Char (its input
// event only empties the textarea); a composition arrives once, at compositionend. Text inserted
// with no composition and no keypress (an emoji picker, dictation) arrives as text input, as
// xterm.js's _inputEvent sends it when no keypress handled the key.
EM_JS(void, voidJsImeSetup, (int preedit, int textInput), {
	const canvas = Module.voidWebTarget;
	const input = document.createElement('textarea');
	for (const [name, value] of [['autocomplete', 'off'], ['autocorrect', 'off'], ['autocapitalize', 'off'],
		['spellcheck', 'false'], ['aria-hidden', 'true'], ['tabindex', '-1']]) {
		input.setAttribute(name, value);
	}
	input.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:1px;margin:0;padding:0;border:0;' +
		'outline:none;resize:none;overflow:hidden;opacity:0;pointer-events:none;';
	canvas.insertAdjacentElement('afterend', input);
	const send = (type, text, cursor) => withStackSave(() => _voidWebImeText(type, stringToUTF8OnStack(text), cursor));
	let pressed = false;
	input.addEventListener('compositionstart', () => { Module.voidComposing = true; });
	input.addEventListener('keypress', () => { pressed = true; });
	input.addEventListener('keyup', () => { pressed = false; });
	input.addEventListener('input', (e) => {
		if (e.isComposing) {
			send(preedit, input.value, input.selectionStart);
			return;
		}
		if (!pressed && e.inputType === 'insertText' && e.data) send(textInput, e.data, 0);
		input.value = '';
	});
	input.addEventListener('compositionend', (e) => {
		Module.voidComposing = false;
		send(preedit, '', 0);
		if (e.data) send(textInput, e.data, 0);
		input.value = '';
	});
	input.addEventListener('keydown', (e) => {
		pressed = false;
		if (e.key === 'Tab') e.preventDefault();
	});
	canvas.addEventListener('pointerdown', () => {
		if (Module.voidImeOn) {
			setTimeout(() => input.focus({ preventScroll: true }), 0);
			return;
		}
		canvas.focus({ preventScroll: true });
		const at = canvas.getRootNode().activeElement ?? document.activeElement;
		if (at && at !== canvas) at.blur();
	});
	Module.voidImeInput = input;
	Module.voidImeOn = false;
	Module.voidComposing = false;
});

EM_JS(int, voidJsComposing, (void), { return Module.voidComposing ? 1 : 0; });

EM_JS(void, voidJsImeFocus, (int on), {
	const input = Module.voidImeInput;
	Module.voidImeOn = on !== 0;
	if (Module.voidImeOn) input.focus({ preventScroll: true });
	else if (document.activeElement === input) input.blur();
});

EM_JS(void, voidJsImeRect, (double x, double y, double w, double h), {
	const input = Module.voidImeInput;
	const r = Module.voidWebTarget.getBoundingClientRect();
	input.style.left = (r.left + x) + 'px';
	input.style.top = (r.top + y) + 'px';
	input.style.width = Math.max(1, w) + 'px';
	input.style.height = Math.max(1, h) + 'px';
	input.style.fontSize = Math.max(1, h) + 'px';
	input.style.lineHeight = Math.max(1, h) + 'px';
});

static void applyImeRect(void) {
	double css[4];
	voidImeCssRect(voidWindowDpiScale(), css);
	voidJsImeRect(css[0], css[1], css[2], css[3]);
}

static void applyImeFocus(void) {
	const int focus = voidImeFocus();
	if (focus != -1) voidJsImeFocus(focus);
}

void voidSetStatusBar(int hidden, int style) { (void)hidden; (void)style; }

void voidSetTextInput(int on) {
	voidImeSetTextInput(on);
	applyImeFocus();
}

void voidSetImeRect(int x, int y, int w, int h) {
	voidImeSetRect(x, y, w, h);
	if (voidImeReady()) applyImeRect();
}

static void imeSetup(void) {
	voidJsImeSetup(VOID_EVENT_PREEDIT, VOID_EVENT_TEXT_INPUT);
	voidImeMarkReady();
	applyImeRect();
	applyImeFocus();
}

// The window bubbles every key so the browser can compose; until text input is on, the keys
// a window that keeps them would have kept from the browser are kept here.
// A key the IME takes while composing reaches the app as neither a key nor a Char.
static bool imeTookKey(const VoidAppEvent *e) { return voidImeTookKey(voidJsComposing(), e->type) != 0; }

static void keepKeysFromBrowser(const VoidAppEvent *e) {
	if (voidImeKeepsFromBrowser(e->type, e->keyCode)) voidWebConsumeEvent();
}

int voidWebCallReturns(msClosure run);

// A page has no process to end, so what the app throws closes its window. The door is not shut down: the
// frame may have left a pass open, which doorShutdown refuses.
static void callOrClose(msClosure app) {
	if (voidWindow.quitOrdered || voidWebCallReturns(app)) return;
	voidWindow.quitOrdered = true;
	voidWindow.cleanupCb = NULL;
}

static void _init(void) {
	imeSetup();
	callOrClose(s_init);
}

// Not `visibility`, which would take the focus and the pointer from the canvas.
EM_JS(void, voidWebCoverCanvas, (int on), {
	const style = document.querySelector('#canvas').style;
	if (on) Module.voidOpacity = style.opacity;
	style.opacity = on ? '0' : Module.voidOpacity;
});

int voidWebFirstFrameHeld(void);

static void _frame(void) {
	static int covered;
	voidRestoreContextIfLost(restoreDoor);
	const int64_t started = voidFrameWorkStart();
	voidTurnLoop();
	const int held = voidWebFirstFrameHeld();
	callOrClose(s_frame);
	if (held != covered) voidWebCoverCanvas(covered = held);
	voidFrameWorkEnd(started);
}

static int s_reqW = 0;
static int s_reqH = 0;
static void _event(const VoidAppEvent *e) {
	if (e->type == VOID_EVENT_RESUMED) voidLoseContext();
	if (imeTookKey(e)) return;
	keepKeysFromBrowser(e);
	voidAppWindowEvent(e);
	if (voidAppEventConsumed()) voidWebConsumeEvent();
}

static void _cleanup(void) { doorShutdown(); }

static void leaveCallerSuspendedWhileFramesRun(void) { emscripten_exit_with_live_runtime(); }

void voidRunConfigured(int w, int h, int sampleCount, int highDpi, msClosure init, msClosure frame) {
	if (voidDriver == VOID_DRIVER_VIEWS) voidFail("voidRun: this document already drives Void through host views");
	voidDriver = VOID_DRIVER_WINDOW;
	s_init = init;
	s_reqW = w;
	s_reqH = h;
	s_frame = frame;
	VoidWebDesc d = {0};
	d.init = _init;
	d.frame = _frame;
	d.event = _event;
	d.cleanup = _cleanup;
	d.sampleCount = sampleCount;
	d.highDpi = highDpi != 0;
	d.title = voidWindowTitleSet() ? voidWindowTitle() : NULL;
	voidWebRun(&d);
	leaveCallerSuspendedWhileFramesRun();
}

void voidRequestedSize(int *w, int *h) { *w = s_reqW; *h = s_reqH; }

void voidRun(int w, int h, msClosure init, msClosure frame) {
	voidRunConfigured(w, h, 4, 1, init, frame);
}

// R3F's shape (react-three-fiber d604b18): one runtime per document, a root per canvas, one
// animation-frame loop over the live roots that cancels itself when none is left
// (core/loop.ts:95-130), and a stop that releases the renderer's context
// (core/renderer.ts:22-42). The canvas reaches C as an id whose selector
// '#void-view-<id>' resolves through emscripten's specialHTMLTargets.
EM_JS(void, voidWebInstallStart, (int needsDevice), {
	if (Module.voidStart) return;
	var live = new Map();
	var nextId = 1;
	var pending = 0;
	var held = [];
	function beginHeld() {
		var waiting = held;
		held = [];
		waiting.forEach(function(start) { setTimeout(start, 0); });
	}
	Module.voidFileSettled = beginHeld;
	function measure(canvas) {
		var dpr = window.devicePixelRatio || 1;
		return {
			w: Math.max(1, Math.round(canvas.clientWidth * dpr)),
			h: Math.max(1, Math.round(canvas.clientHeight * dpr)),
			dpr: dpr,
		};
	}
	function tick() {
		pending = 0;
		_voidWebTurnLoop();
		live.forEach(function(v) {
			var size = measure(v.canvas);
			if (size.w != v.w || size.h != v.h || size.dpr != v.dpr) {
				_voidWebViewResize(v.view, size.w, size.h, size.dpr);
				v.w = size.w; v.h = size.h; v.dpr = size.dpr;
			}
			_voidWebViewFrame(v.view);
		});
		if (live.size) pending = requestAnimationFrame(tick);
	}
	function begin(id, canvas, isStopped) {
		if (isStopped()) return;
		if (!_voidWebMayStart()) {
			held.push(function() { begin(id, canvas, isStopped); });
			if (held.length == 1) requestAnimationFrame(beginHeld);
			return;
		}
		var key = '#void-view-' + id;
		specialHTMLTargets[key] = canvas;
		var size = measure(canvas);
		var view = _voidWebViewCreate(id, size.w, size.h, size.dpr);
		live.set(id, { canvas: canvas, key: key, view: view, w: size.w, h: size.h, dpr: size.dpr });
		if (!pending) pending = requestAnimationFrame(tick);
	}
	Module.voidStart = function(canvas, onError) {
		var id = nextId++;
		var stopped = false;
		function isStopped() { return stopped; }
		if (needsDevice && !Module.preinitializedWebGPUDevice) {
			Promise.resolve()
				.then(function() { return navigator.gpu.requestAdapter(); })
				.then(function(adapter) {
					if (!adapter) throw new Error('navigator.gpu.requestAdapter() gave no adapter');
					return adapter.requestDevice();
				})
				.then(function(device) {
					Module.preinitializedWebGPUDevice = Module.preinitializedWebGPUDevice || device;
					begin(id, canvas, isStopped);
				}, function(error) {
					if (stopped) return;
					var failure = new Error('void: this browser gave no WebGPU device: ' + (error && error.message || error));
					if (onError) onError(failure); else console.error(failure.message);
				});
		} else {
			begin(id, canvas, isStopped);
		}
		return function stop() {
			if (stopped) return;
			stopped = true;
			var v = live.get(id);
			if (!v) return;
			live.delete(id);
			_voidWebViewDestroy(v.view);
			delete specialHTMLTargets[v.key];
			if (!live.size && pending) {
				cancelAnimationFrame(pending);
				pending = 0;
			}
		};
	};
	if (Module.onVoidReady) Module.onVoidReady();
});

void voidWebInstall(void) {
#if defined(VOID_WGPU)
	voidWebInstallStart(1);
#else
	voidWebInstallStart(0);
#endif
	leaveCallerSuspendedWhileFramesRun();
}

// A view starts, its init included, once what voidRun's init would wait for has arrived.
EMSCRIPTEN_KEEPALIVE int voidWebMayStart(void) { return voidWebStartReady(); }
EMSCRIPTEN_KEEPALIVE void voidWebTurnLoop(void) { voidTurnLoop(); }
EMSCRIPTEN_KEEPALIVE int voidWebViewCreate(int id, int w, int h, float scale) {
	return voidViewCreate(id, w, h, scale);
}
EMSCRIPTEN_KEEPALIVE void voidWebViewResize(int view, int w, int h, float scale) {
	voidViewResize(view, w, h, scale);
}
EMSCRIPTEN_KEEPALIVE int voidWebViewFrame(int view) { return voidViewFrame(view); }
EMSCRIPTEN_KEEPALIVE void voidWebViewDestroy(int view) { voidViewDestroy(view); }

typedef struct {
	int id;
	char selector[32];
	int w, h;
#if defined(VOID_WGPU)
	WGPUSurface surface;
	WGPUTexture texture;
	WGPUTextureView view;
	WGPUTexture msaa;
	WGPUTextureView msaaView;
	WGPUTexture depth;
	WGPUTextureView depthView;
#else
	EMSCRIPTEN_WEBGL_CONTEXT_HANDLE context;
#endif
} WebSurface;

static void setupViewsGfx(void);

#if defined(VOID_WGPU)

static WGPUInstance s_instance;
static WGPUDevice s_device;
static WGPUTextureFormat s_format;

static int32_t doorColorFormat(WGPUTextureFormat format) {
	switch (format) {
		case WGPUTextureFormat_RGBA8Unorm: return DOOR_PIXEL_FORMAT_RGBA8;
		case WGPUTextureFormat_BGRA8Unorm: return DOOR_PIXEL_FORMAT_BGRA8;
		default: voidFail("the canvas format 0x%x has no door pixel format", (unsigned)format);
	}
}

void voidWindowDoorSetup(void) {
	doorSetup(voidWebDevice(), NULL, doorColorFormat(voidWebColorFormat()),
		voidScreenDepth() ? DOOR_PIXEL_FORMAT_DEPTH : DOOR_PIXEL_FORMAT_NONE, voidWebSampleCount());
	if (!doorValid()) voidFail("doorSetup on the browser window's WebGPU device failed");
}

EM_JS(int, voidWebPrefersBgra, (void), {
	return navigator.gpu.getPreferredCanvasFormat() == 'bgra8unorm' ? 1 : 0;
});

void voidPlatformDeviceEnsure(void) {
	if (voidDriver == VOID_DRIVER_WINDOW) voidFail("voidViewCreate: this document already runs a Void canvas window");
	if (voidDriver == VOID_DRIVER_VIEWS) return;
	s_instance = wgpuCreateInstance(NULL);
	if (!s_instance) voidFail("voidViewCreate: wgpuCreateInstance failed");
	s_device = emscripten_webgpu_get_device();
	if (!s_device) voidFail("voidViewCreate: no WebGPU device; Module.voidStart requests one");
	s_format = voidWebPrefersBgra() ? WGPUTextureFormat_BGRA8Unorm : WGPUTextureFormat_RGBA8Unorm;
	setupViewsGfx();
	voidDriver = VOID_DRIVER_VIEWS;
}

static void setupViewsGfx(void) {
	doorSetup(s_device, NULL, doorColorFormat(s_format),
		voidScreenDepth() ? DOOR_PIXEL_FORMAT_DEPTH : DOOR_PIXEL_FORMAT_NONE, voidViewsSampleCount());
	if (!doorValid()) voidFail("doorSetup on the WebGPU device failed");
}

static void configure(WebSurface *s) {
	WGPUSurfaceConfiguration c = {0};
	c.device = s_device;
	c.format = s_format;
	c.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc;
	c.width = (uint32_t)s->w;
	c.height = (uint32_t)s->h;
	c.alphaMode = WGPUCompositeAlphaMode_Premultiplied;
	c.presentMode = WGPUPresentMode_Fifo;
	wgpuSurfaceConfigure(s->surface, &c);
}

static void dropAttachments(WebSurface *s) {
	if (s->msaaView) wgpuTextureViewRelease(s->msaaView);
	if (s->msaa) wgpuTextureDestroy(s->msaa);
	if (s->msaa) wgpuTextureRelease(s->msaa);
	if (s->depthView) wgpuTextureViewRelease(s->depthView);
	if (s->depth) wgpuTextureDestroy(s->depth);
	if (s->depth) wgpuTextureRelease(s->depth);
	s->msaaView = s->depthView = NULL;
	s->msaa = s->depth = NULL;
}

static WGPUTextureView makeAttachment(const WebSurface *s, WGPUTexture *texture, WGPUTextureFormat format, int samples) {
	WGPUTextureDescriptor desc = {0};
	desc.usage = WGPUTextureUsage_RenderAttachment;
	desc.dimension = WGPUTextureDimension_2D;
	desc.size.width = (uint32_t)s->w;
	desc.size.height = (uint32_t)s->h;
	desc.size.depthOrArrayLayers = 1;
	desc.format = format;
	desc.mipLevelCount = 1;
	desc.sampleCount = (uint32_t)samples;
	*texture = wgpuDeviceCreateTexture(s_device, &desc);
	if (!*texture) voidFail("the %dx%d target at %d samples failed", s->w, s->h, samples);
	const WGPUTextureView view = wgpuTextureCreateView(*texture, NULL);
	if (!view) voidFail("the view of the %d-sample target failed", samples);
	return view;
}

// sokol_app's own WebGPU swapchain does the same: the pass renders into a multisampled texture
// and resolves into the canvas texture (sokol_app.h _sapp_wgpu_create_swapchain).
static void makeAttachments(WebSurface *s) {
	dropAttachments(s);
	const int samples = voidViewsSampleCount();
	if (samples > 1) s->msaaView = makeAttachment(s, &s->msaa, s_format, samples);
	if (voidScreenDepth()) s->depthView = makeAttachment(s, &s->depth, WGPUTextureFormat_Depth32Float, samples);
}

static bool makeSurface(WebSurface *s) {
	WGPUEmscriptenSurfaceSourceCanvasHTMLSelector canvas = {0};
	canvas.chain.sType = WGPUSType_EmscriptenSurfaceSourceCanvasHTMLSelector;
	canvas.selector = (WGPUStringView){ .data = s->selector, .length = WGPU_STRLEN };
	WGPUSurfaceDescriptor desc = {0};
	desc.nextInChain = &canvas.chain;
	s->surface = wgpuInstanceCreateSurface(s_instance, &desc);
	if (!s->surface) return false;
	configure(s);
	makeAttachments(s);
	return true;
}

static void resizeSurface(WebSurface *s) {
	configure(s);
	makeAttachments(s);
}

int voidPlatformSurfaceReady(void *surface) { (void)surface; return 1; }

int voidPlatformSurfaceAcquire(void *surface) {
	WebSurface *s = (WebSurface *)surface;
	voidRestoreContextIfLost(restoreDoor);
	WGPUSurfaceTexture current = {0};
	wgpuSurfaceGetCurrentTexture(s->surface, &current);
	if (current.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal
		&& current.status != WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) {
		if (current.texture) wgpuTextureRelease(current.texture);
		return 0;
	}
	s->texture = current.texture;
	s->view = wgpuTextureCreateView(current.texture, NULL);
	return 1;
}

static void *viewRenderView(const WebSurface *s) { return s->msaaView ? s->msaaView : s->view; }
static void *viewResolveView(const WebSurface *s) { return s->msaaView ? s->view : NULL; }

int voidPlatformSurfacePresent(void *surface) {
	WebSurface *s = (WebSurface *)surface;
	if (s->view) wgpuTextureViewRelease(s->view);
	if (s->texture) wgpuTextureRelease(s->texture);
	s->view = NULL;
	s->texture = NULL;
	return 1;
}

static void dropSurface(WebSurface *s) {
	dropAttachments(s);
	wgpuSurfaceUnconfigure(s->surface);
	wgpuSurfaceRelease(s->surface);
}

#else // VOID_GLES3

static WebSurface *s_glView = NULL;

void voidWindowDoorSetup(void) {
	voidWebMakeContext(voidScreenDepth() != 0);
	doorSetup(NULL, NULL, DOOR_PIXEL_FORMAT_RGBA8,
		voidScreenDepth() ? DOOR_PIXEL_FORMAT_DEPTH : DOOR_PIXEL_FORMAT_NONE, voidWebSampleCount());
	if (!doorValid()) voidFail("doorSetup on the browser window's WebGL2 context failed");
}

void voidPlatformDeviceEnsure(void) {
	if (voidDriver == VOID_DRIVER_WINDOW) voidFail("voidViewCreate: this document already runs a Void canvas window");
	if (voidDriver == VOID_DRIVER_VIEWS) return;
	voidDriver = VOID_DRIVER_VIEWS;
}

static void setupViewsGfx(void) {
	doorSetup(NULL, NULL, DOOR_PIXEL_FORMAT_RGBA8,
		voidScreenDepth() ? DOOR_PIXEL_FORMAT_DEPTH : DOOR_PIXEL_FORMAT_NONE, voidViewsSampleCount());
	if (!doorValid()) voidFail("doorSetup on the WebGL2 context failed");
}

// A restored context has no extension enabled, and emscripten enables them once per handle
// (as platform/web/window.c does for the window's canvas).
EM_JS(void, voidViewEnableExtensionsAgain, (EMSCRIPTEN_WEBGL_CONTEXT_HANDLE handle), {
	var context = GL.getContext(handle);
	context.initExtensionsDone = false;
	GL.initExtensions(context);
});

// The browser took the view's context or gave it back; the next acquire sets the door up again,
// as the --target=js host does (host/gpu.jms onLost, onRestored).
static bool viewContextChanged(int type, const void *reserved, void *userData) {
	(void)reserved;
	WebSurface *s = (WebSurface *)userData;
	if (type == EMSCRIPTEN_EVENT_WEBGLCONTEXTLOST) {
		voidLoseContext();
	} else if (type == EMSCRIPTEN_EVENT_WEBGLCONTEXTRESTORED) {
		emscripten_webgl_make_context_current(s->context);
		voidViewEnableExtensionsAgain(s->context);
	}
	return true;
}

static void watchContext(WebSurface *s, bool on) {
	emscripten_set_webglcontextlost_callback(s->selector, on ? s : NULL, true, on ? viewContextChanged : NULL);
	emscripten_set_webglcontextrestored_callback(s->selector, on ? s : NULL, true, on ? viewContextChanged : NULL);
}

// A WebGL2 context belongs to its canvas, so the device of this driver is the one live view's
// context: a second live view is refused, and a view made after a stop sets the door up again
// on its own context, which bumps doorContextGeneration so the owners of the old ids drop them.
static bool makeSurface(WebSurface *s) {
	if (s_glView) {
		voidFail("voidViewCreate: WebGL2 runs one view at a time; stop view %d first", s_glView->id);
	}
	EmscriptenWebGLContextAttributes attrs;
	emscripten_webgl_init_context_attributes(&attrs);
	attrs.majorVersion = 2;
	attrs.alpha = true;
	attrs.premultipliedAlpha = true;
	attrs.antialias = voidViewsSampleCount() > 1;
	attrs.depth = voidScreenDepth() != 0;
	attrs.stencil = false;
	s->context = emscripten_webgl_create_context(s->selector, &attrs);
	if (s->context <= 0) return false;
	emscripten_webgl_make_context_current(s->context);
	emscripten_set_canvas_element_size(s->selector, s->w, s->h);
	setupViewsGfx();
	watchContext(s, true);
	s_glView = s;
	return true;
}

static void resizeSurface(WebSurface *s) { emscripten_set_canvas_element_size(s->selector, s->w, s->h); }

int voidPlatformSurfaceReady(void *surface) { (void)surface; return 1; }

int voidPlatformSurfaceAcquire(void *surface) {
	WebSurface *s = (WebSurface *)surface;
	if (emscripten_is_webgl_context_lost(s->context)) return 0;
	emscripten_webgl_make_context_current(s->context);
	voidRestoreContextIfLost(restoreDoor);
	return 1;
}

static void *viewRenderView(const WebSurface *s) {
	(void)s;
	return NULL;
}

static void *viewResolveView(const WebSurface *s) {
	(void)s;
	return NULL;
}

int voidPlatformSurfacePresent(void *surface) { (void)surface; return 1; }

EM_JS(void, voidWebLoseContext, (EMSCRIPTEN_WEBGL_CONTEXT_HANDLE handle), {
	var gl = GL.getContext(handle).GLctx;
	var lose = gl.getExtension('WEBGL_lose_context');
	if (lose) lose.loseContext();
});

static void dropSurface(WebSurface *s) {
	watchContext(s, false);
	emscripten_webgl_make_context_current(s->context);
	doorShutdown();
	voidWebLoseContext(s->context);
	emscripten_webgl_destroy_context(s->context);
	s_glView = NULL;
}

#endif

void voidPlatformRunInit(msClosure init) { voidCallClosure(init); }

void *voidPlatformSurfaceCreate(const void *native, int w, int h) {
	WebSurface *s = (WebSurface *)calloc(1, sizeof(WebSurface));
	if (!s) voidFail("voidViewCreate: out of memory for a web surface");
	s->id = (int)(intptr_t)native;
	snprintf(s->selector, sizeof s->selector, "#void-view-%d", s->id);
	s->w = w;
	s->h = h;
	if (!makeSurface(s)) {
		free(s);
		return NULL;
	}
	return s;
}

void voidPlatformSurfaceResize(void *surface, int w, int h) {
	WebSurface *s = (WebSurface *)surface;
	s->w = w;
	s->h = h;
	resizeSurface(s);
}

void voidPlatformSurfaceDestroy(void *surface) {
	WebSurface *s = (WebSurface *)surface;
	dropSurface(s);
	free(s);
}

long long voidPlatformSurfaceNative(void *surface) { return ((WebSurface *)surface)->id; }

int32_t voidSwapchainWidth(void) {
	return voidDriverFor("beginPass") == VOID_DRIVER_VIEWS ? voidViewsFbWidth() : voidWindowWidth();
}

int32_t voidSwapchainHeight(void) {
	return voidDriverFor("beginPass") == VOID_DRIVER_VIEWS ? voidViewsFbHeight() : voidWindowHeight();
}

int32_t voidSwapchainSampleCount(void) {
	return voidDriverFor("beginPass") == VOID_DRIVER_VIEWS ? voidViewsSampleCount() : voidWebSampleCount();
}

void *voidSwapchainRenderView(void) {
	if (voidDriverFor("beginPass") == VOID_DRIVER_VIEWS) return viewRenderView((const WebSurface *)voidViewsCurrentSurface());
#if defined(VOID_WGPU)
	return voidWebRenderView();
#else
	return NULL;
#endif
}

void *voidSwapchainResolveView(void) {
	if (voidDriverFor("beginPass") == VOID_DRIVER_VIEWS) return viewResolveView((const WebSurface *)voidViewsCurrentSurface());
#if defined(VOID_WGPU)
	return voidWebResolveView();
#else
	return NULL;
#endif
}

void *voidSwapchainDepthStencilView(void) {
#if defined(VOID_WGPU)
	if (voidDriverFor("beginPass") == VOID_DRIVER_VIEWS) return ((const WebSurface *)voidViewsCurrentSurface())->depthView;
	return voidScreenDepth() ? voidWebDepthStencilView() : NULL;
#else
	return NULL;
#endif
}

void voidDriverPresent(void) {
	if (voidDriver == VOID_DRIVER_VIEWS) voidViewsPresent();
}
