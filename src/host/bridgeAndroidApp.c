// Void sokol driver — Android app. voidRun is an activity whose root view (android/app
// VoidAppView.java) renders through the views driver (viewsExports.cms over bridgeAndroid.c on GLES3
// or bridgeAndroidVulkan.c on Vulkan) and
// feeds the window event surface (appWindow.ms), as bridgeIosApp.m does on iOS. NativeApp.start adds
// a view per activity; the first one's app thread runs MsMain; its main_ calls voidRun, which records the closures and
// returns. The voidAndroidApp* entries run on the UI thread, everything else here on the app thread.

#include <android/log.h>
#include <android/native_window_jni.h>
#include <jni.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../platform/frameTiming.h"
#include "bridge.h"
#include "viewsExports.h"
#include "appWindow.h"
#include "androidApp.h"

extern void MsMain(void);

// Asset loaders use relative paths ("assets/test.png"); the host extracts APK assets to a
// real dir and tells us its root, so init2d's loads resolve (scoped chdir, like iOS bundles).
static char g_assetRoot[1024] = {0};

void voidEmbedSetAssetRoot(const char *p) {
	const size_t n = strlen(p);
	if (n >= sizeof(g_assetRoot)) voidFail("voidEmbedSetAssetRoot: the path is %zu bytes, longer than %zu", n, sizeof(g_assetRoot) - 1);
	memcpy(g_assetRoot, p, n + 1);
}

const char *voidAndroidAssetDir(void) { return g_assetRoot; }

static JavaVM *s_vm;
static jobject s_loader, s_activity, s_view;
static jmethodID s_setRunning, s_setTextInput, s_setStatusBar, s_newIntent, s_postToApp, s_finishActivity;
static ANativeWindow *s_window;
static VoidViewId s_viewId;
static int s_running;
static int s_reqW, s_reqH;
static uint64_t s_frameCount;
static int s_fbW = 1, s_fbH = 1;
static float s_scale = 1.0f;
static float s_displayRate;
static uint32_t s_modifiers;
static int s_textInput;
static int s_statusBarSet, s_statusBarHidden, s_statusBarStyle;
static VoidFrameTiming s_timing;

uint64_t voidAndroidFrameCount(void) { return s_frameCount; }
int voidAndroidWidth(void) { return s_fbW; }
int voidAndroidHeight(void) { return s_fbH; }
bool voidAndroidValid(void) { return s_running != 0; }
float voidAndroidScale(void) { return s_scale; }
float voidAndroidDisplayRate(void) { return s_displayRate; }
uint32_t voidAndroidModifiers(void) { return s_modifiers; }
double voidAndroidFrameDuration(void) { return s_timing.smoothDt; }

static void check(JNIEnv *e, const char *op) {
	if (!(*e)->ExceptionCheck(e)) return;
	(*e)->ExceptionDescribe(e);
	voidFail("Android app driver: %s threw", op);
}

// VoidAppView asks for the fastest mode and the system may lower it for heat, so the rate is read
// again every DISPLAY_RATE_FRAMES frames, not only when the surface comes.
#define DISPLAY_RATE_FRAMES 60

static void readDisplayRate(JNIEnv *e, jobject view) {
	jobject display = (*e)->CallObjectMethod(e, view,
		(*e)->GetMethodID(e, (*e)->GetObjectClass(e, view), "getDisplay", "()Landroid/view/Display;"));
	check(e, "View.getDisplay");
	if (display == NULL) return;
	s_displayRate = (*e)->CallFloatMethod(e, display,
		(*e)->GetMethodID(e, (*e)->GetObjectClass(e, display), "getRefreshRate", "()F"));
	check(e, "Display.getRefreshRate");
	(*e)->DeleteLocalRef(e, display);
}

static VoidKeyCode keyOfAndroid(int code) {
	if (code >= 29 && code <= 54) return (VoidKeyCode)(VOID_KEY_A + (code - 29));
	if (code >= 7 && code <= 16) return (VoidKeyCode)(VOID_KEY_0 + (code - 7));
	if (code >= 131 && code <= 142) return (VoidKeyCode)(VOID_KEY_F1 + (code - 131));
	switch (code) {
		case 19: return VOID_KEY_UP;
		case 20: return VOID_KEY_DOWN;
		case 21: return VOID_KEY_LEFT;
		case 22: return VOID_KEY_RIGHT;
		case 55: return VOID_KEY_COMMA;
		case 56: return VOID_KEY_PERIOD;
		case 57: return VOID_KEY_LEFT_ALT;
		case 58: return VOID_KEY_RIGHT_ALT;
		case 59: return VOID_KEY_LEFT_SHIFT;
		case 60: return VOID_KEY_RIGHT_SHIFT;
		case 61: return VOID_KEY_TAB;
		case 62: return VOID_KEY_SPACE;
		case 66: return VOID_KEY_ENTER;
		case 67: return VOID_KEY_BACKSPACE;
		case 68: return VOID_KEY_GRAVE_ACCENT;
		case 69: return VOID_KEY_MINUS;
		case 70: return VOID_KEY_EQUAL;
		case 71: return VOID_KEY_LEFT_BRACKET;
		case 72: return VOID_KEY_RIGHT_BRACKET;
		case 73: return VOID_KEY_BACKSLASH;
		case 74: return VOID_KEY_SEMICOLON;
		case 75: return VOID_KEY_APOSTROPHE;
		case 76: return VOID_KEY_SLASH;
		case 92: return VOID_KEY_PAGE_UP;
		case 93: return VOID_KEY_PAGE_DOWN;
		case 111: return VOID_KEY_ESCAPE;
		case 112: return VOID_KEY_DELETE;
		case 113: return VOID_KEY_LEFT_CONTROL;
		case 114: return VOID_KEY_RIGHT_CONTROL;
		case 115: return VOID_KEY_CAPS_LOCK;
		case 117: return VOID_KEY_LEFT_SUPER;
		case 118: return VOID_KEY_RIGHT_SUPER;
		case 122: return VOID_KEY_HOME;
		case 123: return VOID_KEY_END;
		case 124: return VOID_KEY_INSERT;
		case 160: return VOID_KEY_KP_ENTER;
		default: return VOID_KEY_INVALID;
	}
}

// KeyEvent.META_SHIFT_ON, META_ALT_ON, META_CTRL_ON and META_META_ON.
static uint32_t modifiersOf(int meta) {
	uint32_t m = 0;
	if (meta & 0x1) m |= VOID_MODIFIER_SHIFT;
	if (meta & 0x2) m |= VOID_MODIFIER_ALT;
	if (meta & 0x1000) m |= VOID_MODIFIER_CTRL;
	if (meta & 0x10000) m |= VOID_MODIFIER_SUPER;
	return m;
}

static int isChord(uint32_t modifiers) { return (modifiers & (VOID_MODIFIER_CTRL | VOID_MODIFIER_SUPER)) != 0; }
static int chordHeld(void) { return isChord(s_modifiers); }

static int typesText(int down, int unicode, uint32_t modifiers) {
	return down && unicode >= 0x20 && unicode != 0x7F && !isChord(modifiers);
}

static size_t putUtf8(char *out, uint32_t c) {
	if (c < 0x80) { out[0] = (char)c; return 1; }
	if (c < 0x800) { out[0] = (char)(0xC0 | (c >> 6)); out[1] = (char)(0x80 | (c & 0x3F)); return 2; }
	if (c < 0x10000) {
		out[0] = (char)(0xE0 | (c >> 12)); out[1] = (char)(0x80 | ((c >> 6) & 0x3F)); out[2] = (char)(0x80 | (c & 0x3F));
		return 3;
	}
	out[0] = (char)(0xF0 | (c >> 18)); out[1] = (char)(0x80 | ((c >> 12) & 0x3F));
	out[2] = (char)(0x80 | ((c >> 6) & 0x3F)); out[3] = (char)(0x80 | (c & 0x3F));
	return 4;
}

// The codepoints of a Java string, which JNI's own UTF-8 would give as separate surrogate halves.
static size_t codepointsOf(JNIEnv *e, jstring s, uint32_t *out, size_t cap) {
	const jsize n = (*e)->GetStringLength(e, s);
	const jchar *units = (*e)->GetStringChars(e, s, NULL);
	size_t count = 0;
	for (jsize i = 0; i < n && count < cap; i++) {
		uint32_t c = units[i];
		if (c >= 0xD800 && c < 0xDC00 && i + 1 < n && units[i + 1] >= 0xDC00 && units[i + 1] < 0xE000) {
			c = 0x10000 + ((c - 0xD800) << 10) + (units[i + 1] - 0xDC00);
			i++;
		}
		out[count++] = c;
	}
	(*e)->ReleaseStringChars(e, s, units);
	return count;
}

typedef struct {
	char *utf8;
	uint32_t *codepoints;
	size_t count;
} JavaText;

static JavaText textOf(JNIEnv *e, jstring s) {
	const size_t units = (size_t)(*e)->GetStringLength(e, s);
	JavaText t = { malloc(units * 3 + 1), malloc((units + 1) * sizeof(uint32_t)), 0 };
	if (!t.utf8 || !t.codepoints) voidFail("text input: out of memory for %zu UTF-16 units", units);
	t.count = codepointsOf(e, s, t.codepoints, units);
	size_t at = 0;
	for (size_t i = 0; i < t.count; i++) at += putUtf8(t.utf8 + at, t.codepoints[i]);
	t.utf8[at] = '\0';
	return t;
}

static void textFree(JavaText t) {
	free(t.utf8);
	free(t.codepoints);
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeCommit(JNIEnv *e, jobject self, jstring text) {
	(void)self;
	if (chordHeld()) return;
	JavaText t = textOf(e, text);
	voidMobileCommit(s_textInput, t.utf8, t.codepoints, t.count);
	textFree(t);
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativePreedit(JNIEnv *e, jobject self, jstring text, jint cursor) {
	(void)self;
	if (!s_textInput) return;
	JavaText t = textOf(e, text);
	voidAppTextDeliver(VOID_EVENT_PREEDIT, t.utf8, cursor);
	textFree(t);
}

JNIEXPORT jboolean JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeHandlesKey(JNIEnv *e, jclass cls,
	jboolean down, jint keyCode, jint metaState, jint unicode) {
	(void)e; (void)cls;
	return keyOfAndroid(keyCode) != VOID_KEY_INVALID || typesText(down, unicode, modifiersOf(metaState));
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeKey(JNIEnv *e, jobject self,
	jboolean down, jint keyCode, jint metaState, jint repeat, jint unicode) {
	(void)e; (void)self;
	s_modifiers = modifiersOf(metaState);
	const VoidKeyCode code = keyOfAndroid(keyCode);
	if (code != VOID_KEY_INVALID) voidMobileKey(down ? VOID_EVENT_KEY_DOWN : VOID_EVENT_KEY_UP, code, repeat > 0);
	if (typesText(down, unicode, s_modifiers)) {
		char utf8[5];
		const uint32_t c = (uint32_t)unicode;
		utf8[putUtf8(utf8, c)] = '\0';
		voidMobileCommit(s_textInput, utf8, &c, 1);
	}
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeTouch(JNIEnv *e, jobject self,
	jint phase, jlongArray ids, jfloatArray xs, jfloatArray ys, jint changed) {
	(void)self;
	static const VoidAppEventType types[] = {
		VOID_EVENT_TOUCHES_BEGAN, VOID_EVENT_TOUCHES_MOVED, VOID_EVENT_TOUCHES_ENDED, VOID_EVENT_TOUCHES_CANCELLED,
	};
	if (phase < 0 || phase > 3) voidFail("Android app driver: touch phase %d is not one of VoidAppView's four", phase);
	VoidAppEvent ev = voidMobileEvent(types[phase]);
	jsize n = (*e)->GetArrayLength(e, ids);
	if (n > VOID_MAX_TOUCHPOINTS) n = VOID_MAX_TOUCHPOINTS;
	jlong *id = (*e)->GetLongArrayElements(e, ids, NULL);
	jfloat *x = (*e)->GetFloatArrayElements(e, xs, NULL);
	jfloat *y = (*e)->GetFloatArrayElements(e, ys, NULL);
	for (jsize i = 0; i < n; i++) {
		VoidTouchPoint *p = &ev.touches[i];
		p->identifier = (uintptr_t)id[i];
		p->x = x[i];
		p->y = y[i];
		p->changed = changed < 0 || changed == i;
	}
	ev.touchCount = n;
	(*e)->ReleaseLongArrayElements(e, ids, id, JNI_ABORT);
	(*e)->ReleaseFloatArrayElements(e, xs, x, JNI_ABORT);
	(*e)->ReleaseFloatArrayElements(e, ys, y, JNI_ABORT);
	voidAppDeliver(&ev);
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeInsets(JNIEnv *e, jobject self,
	jint top, jint left, jint bottom, jint right, jint keyboard) {
	(void)e; (void)self;
	const int changed = top != voidSafeAreaTop() || left != voidSafeAreaLeft() || bottom != voidSafeAreaBottom() ||
		right != voidSafeAreaRight() || keyboard != voidKeyboardHeight();
	voidAppSetSafeArea((float)top, (float)left, (float)bottom, (float)right);
	voidAppSetKeyboard((float)keyboard);
	if (changed && s_viewId != 0) voidMobileSend(VOID_EVENT_RESIZED);
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeFocus(JNIEnv *e, jobject self, jboolean focused) {
	(void)e; (void)self;
	if (!focused) {
		s_modifiers = 0;
		voidMobileReleaseKeys();
	}
	if (s_viewId != 0) voidMobileSend(focused ? VOID_EVENT_FOCUSED : VOID_EVENT_UNFOCUSED);
}

static void dropView(void) {
	if (s_viewId != 0) voidViewDestroy(s_viewId);
	s_viewId = 0;
	if (s_window) ANativeWindow_release(s_window);
	s_window = NULL;
}

JNIEXPORT jboolean JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeSurface(JNIEnv *e, jobject self, jobject surface, jint width, jint height) {
	readDisplayRate(e, self);
	s_fbW = width > 0 ? width : 1;
	s_fbH = height > 0 ? height : 1;
	if (s_viewId == 0) {
		s_window = ANativeWindow_fromSurface(e, surface);
		if (!s_window) return JNI_FALSE;
		if (ANativeWindow_getWidth(s_window) < 0) {
			dropView();
			return JNI_FALSE;
		}
		s_viewId = voidViewCreate((long long)(intptr_t)s_window, s_fbW, s_fbH, s_scale);
	} else {
		voidViewResize(s_viewId, s_fbW, s_fbH, s_scale);
	}
	voidMobileSend(VOID_EVENT_RESIZED);
	return JNI_TRUE;
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeSurfaceGone(JNIEnv *e, jobject self) {
	(void)e; (void)self;
	dropView();
}

JNIEXPORT jboolean JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeFrame(JNIEnv *e, jobject self) {
	if (s_viewId == 0) return JNI_FALSE;
	s_frameCount++;
	if (s_frameCount % DISPLAY_RATE_FRAMES == 0) readDisplayRate(e, self);
	voidFrameTimingUpdate(&s_timing, 0.0);
	voidTurnLoop();
	voidViewFrame(s_viewId);
	return voidViewShows(s_viewId) ? JNI_TRUE : JNI_FALSE;
}

static int s_logPipe[2];

static void *pumpLog(void *arg) {
	(void)arg;
	char line[1024];
	FILE *in = fdopen(s_logPipe[0], "r");
	while (in && fgets(line, sizeof line, in)) {
		const size_t n = strlen(line);
		if (n > 0 && line[n - 1] == '\n') line[n - 1] = '\0';
		__android_log_write(ANDROID_LOG_INFO, "MetaScript", line);
	}
	return NULL;
}

// An app process has no reader on stdout and stderr; console.log and voidFail go to logcat instead.
static void logToLogcat(void) {
	if (pipe(s_logPipe) != 0) return;
	setvbuf(stdout, NULL, _IOLBF, 0);
	setvbuf(stderr, NULL, _IONBF, 0);
	dup2(s_logPipe[1], STDOUT_FILENO);
	dup2(s_logPipe[1], STDERR_FILENO);
	pthread_t reader;
	if (pthread_create(&reader, NULL, pumpLog, NULL) == 0) pthread_detach(reader);
}

static jobject callObject(JNIEnv *e, jobject target, const char *name, const char *sig) {
	jclass cls = (*e)->GetObjectClass(e, target);
	jobject out = (*e)->CallObjectMethod(e, target, (*e)->GetMethodID(e, cls, name, sig));
	check(e, name);
	return out;
}

static void enterFilesDir(JNIEnv *e) {
	jobject dir = callObject(e, s_activity, "getFilesDir", "()Ljava/io/File;");
	jstring path = (jstring)callObject(e, dir, "getAbsolutePath", "()Ljava/lang/String;");
	const char *p = (*e)->GetStringUTFChars(e, path, NULL);
	if (chdir(p) != 0) voidFail("Android app driver: cannot enter the files dir %s", p);
	(*e)->ReleaseStringUTFChars(e, path, p);
}

static jclass appClass(JNIEnv *e, const char *dotted) {
	jclass loaderClass = (*e)->GetObjectClass(e, s_loader);
	jmethodID loadClass = (*e)->GetMethodID(e, loaderClass, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
	jstring name = (*e)->NewStringUTF(e, dotted);
	jclass cls = (jclass)(*e)->CallObjectMethod(e, s_loader, loadClass, name);
	check(e, dotted);
	return cls;
}

static void dropGlobalRef(JNIEnv *e, void *ref) { (*e)->DeleteGlobalRef(e, (jobject)ref); }

void voidAndroidAppStart(JNIEnv *e, jobject root) {
	if (!s_vm) {
		(*e)->GetJavaVM(e, &s_vm);
		logToLogcat();
	}
	const jobject ended[] = { s_view, s_activity, s_loader };
	(*e)->PushLocalFrame(e, 32);
	jobject context = callObject(e, root, "getContext", "()Landroid/content/Context;");
	s_activity = (*e)->NewGlobalRef(e, context);
	s_loader = (*e)->NewGlobalRef(e, callObject(e, context, "getClassLoader", "()Ljava/lang/ClassLoader;"));
	jobject resources = callObject(e, context, "getResources", "()Landroid/content/res/Resources;");
	jobject metrics = callObject(e, resources, "getDisplayMetrics", "()Landroid/util/DisplayMetrics;");
	s_scale = (*e)->GetFloatField(e, metrics, (*e)->GetFieldID(e, (*e)->GetObjectClass(e, metrics), "density", "F"));
	check(e, "DisplayMetrics.density");
	enterFilesDir(e);

	jclass viewClass = appClass(e, "dev.metascript.voidapp.VoidAppView");
	jobject view = (*e)->NewObject(e, viewClass, (*e)->GetMethodID(e, viewClass, "<init>", "(Landroid/content/Context;)V"), context);
	check(e, "new VoidAppView");
	s_view = (*e)->NewGlobalRef(e, view);
	s_setRunning = (*e)->GetMethodID(e, viewClass, "setRunning", "(Z)V");
	s_setTextInput = (*e)->GetMethodID(e, viewClass, "setTextInput", "(Z)V");
	s_setStatusBar = (*e)->GetMethodID(e, viewClass, "setStatusBar", "(ZZ)V");
	s_newIntent = (*e)->GetMethodID(e, viewClass, "newIntent", "(Landroid/content/Intent;)V");
	s_postToApp = (*e)->GetMethodID(e, viewClass, "postToApp", "(JJ)V");
	s_finishActivity = (*e)->GetMethodID(e, viewClass, "finishActivity", "()V");
	(*e)->CallVoidMethod(e, view, (*e)->GetMethodID(e, viewClass, "start", "()V"));
	check(e, "VoidAppView.start");
	(*e)->CallVoidMethod(e, view, (*e)->GetMethodID(e, viewClass, "attach", "(Landroid/widget/FrameLayout;)V"), root);
	check(e, "VoidAppView.attach");
	for (int i = 0; i < 3; i++) {
		if (ended[i]) voidAndroidPostToApp(dropGlobalRef, ended[i]);
	}
	(*e)->PopLocalFrame(e, NULL);
}

static void sendTextInput(JNIEnv *e, jobject view) {
	(*e)->CallVoidMethod(e, view, s_setTextInput, s_textInput ? JNI_TRUE : JNI_FALSE);
	check(e, "VoidAppView.setTextInput");
}

static void sendStatusBar(JNIEnv *e, jobject view) {
	(*e)->CallVoidMethod(e, view, s_setStatusBar, s_statusBarHidden ? JNI_TRUE : JNI_FALSE,
		s_statusBarStyle == 2 ? JNI_TRUE : JNI_FALSE);
	check(e, "VoidAppView.setStatusBar");
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeStart(JNIEnv *e, jobject self) {
	if (s_running) {
		sendTextInput(e, self);
		if (s_statusBarSet) sendStatusBar(e, self);
		return;
	}
	MsMain();
	if (!s_running) voidFail("NativeApp.start: the program returned without calling voidRun");
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeRunning(JNIEnv *e, jobject self, jboolean on) {
	(void)e; (void)self;
	if (s_frameCount > 0) voidMobileSend(on ? VOID_EVENT_RESUMED : VOID_EVENT_SUSPENDED);
}

static void setRunning(JNIEnv *e, jboolean on) {
	if (!s_view) return;
	(*e)->CallVoidMethod(e, s_view, s_setRunning, on);
	check(e, "VoidAppView.setRunning");
}

void voidAndroidAppPause(JNIEnv *e) { setRunning(e, JNI_FALSE); }
void voidAndroidAppResume(JNIEnv *e) { setRunning(e, JNI_TRUE); }

static void (*s_intentHandler)(JNIEnv *, jobject);

void voidAndroidSetIntentHandler(void (*handler)(JNIEnv *, jobject)) { s_intentHandler = handler; }

void voidAndroidAppNewIntent(JNIEnv *e, jobject intent) {
	if (!s_view) return;
	(*e)->CallVoidMethod(e, s_view, s_newIntent, intent);
	check(e, "VoidAppView.newIntent");
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeIntent(JNIEnv *e, jobject self, jobject intent) {
	(void)self;
	if (!s_intentHandler) return;
	s_intentHandler(e, intent);
	check(e, "the intent handler");
}

void voidAndroidPostToApp(void (*run)(JNIEnv *, void *), void *arg) {
	JNIEnv *e = voidAndroidEnv();
	(*e)->CallVoidMethod(e, s_view, s_postToApp, (jlong)(intptr_t)run, (jlong)(intptr_t)arg);
	check(e, "VoidAppView.postToApp");
}

JNIEXPORT void JNICALL Java_dev_metascript_voidapp_VoidAppView_nativeRun(JNIEnv *e, jobject self, jlong run, jlong arg) {
	(void)self;
	((void (*)(JNIEnv *, void *))(intptr_t)run)(e, (void *)(intptr_t)arg);
	check(e, "a function given to voidAndroidPostToApp");
}

JNIEnv *voidAndroidEnv(void) {
	JNIEnv *e = NULL;
	if (!s_vm || (*s_vm)->GetEnv(s_vm, (void **)&e, JNI_VERSION_1_6) != JNI_OK) {
		voidFail("voidAndroidEnv: called before NativeApp.start or off a Java thread");
	}
	return e;
}

void voidAndroidRequestQuit(void) {
	JNIEnv *e = voidAndroidEnv();
	(*e)->CallVoidMethod(e, s_view, s_finishActivity);
	check(e, "VoidAppView.finishActivity");
}

jobject voidAndroidClassLoader(void) { return s_loader; }
jobject voidAndroidActivity(void) { return s_activity; }

void voidRequestedSize(int *w, int *h) { *w = s_reqW; *h = s_reqH; }

void voidRunConfigured(int w, int h, int sampleCount, int highDpi, msClosure init, msClosure frame) {
	if (s_running) voidFail("voidRun: the Android app is already running");
	if (!s_vm) voidFail("voidRun: an Android app runs from NativeApp.start; this process has no app shell");
	if (!highDpi) voidFail("voidRunConfigured: highDpi 0 is not supported by the Android app driver");
	s_running = 1;
	voidFrameTimingInit(&s_timing);
	s_reqW = w;
	s_reqH = h;
	voidEmbedRegister(init, frame);
	voidViewsSetSampleCount(sampleCount);
}

void voidRun(int w, int h, msClosure init, msClosure frame) {
	voidRunConfigured(w, h, 1, 1, init, frame);
}

void voidSetTextInput(int on) {
	const int was = s_textInput;
	s_textInput = on ? 1 : 0;
	if (!s_view || was == s_textInput) return;
	sendTextInput(voidAndroidEnv(), s_view);
}

void voidSetStatusBar(int hidden, int style) {
	if (s_statusBarSet && s_statusBarHidden == hidden && s_statusBarStyle == style) return;
	s_statusBarSet = 1;
	s_statusBarHidden = hidden;
	s_statusBarStyle = style;
	if (s_view) sendStatusBar(voidAndroidEnv(), s_view);
}

void voidSetImeRect(int x, int y, int w, int h) { (void)x; (void)y; (void)w; (void)h; }
