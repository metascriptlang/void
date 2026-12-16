#ifndef VOID_SOKOL_ANDROID_APP_H
#define VOID_SOKOL_ANDROID_APP_H

#include <jni.h>
#include <stdbool.h>
#include <stdint.h>

// The Android app driver (bridgeAndroidApp.c), driven by the shell's NativeApp calls on the UI
// thread; androidAppEntry.c forwards them. MsMain, whose main_ must call voidRun, and every closure
// of the program run on the app thread, which the UI thread never waits for: do not count on their
// being the same thread or different ones.
void voidAndroidAppStart(JNIEnv *env, jobject root);
void voidAndroidAppPause(JNIEnv *env);
void voidAndroidAppResume(JNIEnv *env);
void voidAndroidAppDestroy(JNIEnv *env);
void voidAndroidAppNewIntent(JNIEnv *env, jobject intent);

// `handler` gets each Intent the activity's onNewIntent receives while the app runs, on the app
// thread; `intent` is a local reference. The launch intent is the activity's getIntent() instead.
void voidAndroidSetIntentHandler(void (*handler)(JNIEnv *env, jobject intent));

// Runs `run(env, arg)` on the app thread, after what is already queued there; call it from any Java
// thread once the program has started. A Java callback on the UI thread reaches the program this way.
void voidAndroidPostToApp(void (*run)(JNIEnv *env, void *arg), void *arg);

// For code that reaches Java from a Java thread after start: the env, the app's class loader
// (FindClass sees only system classes from a native callback) and the activity, whose Views and
// window belong to the UI thread.
JNIEnv *voidAndroidEnv(void);
jobject voidAndroidClassLoader(void);
jobject voidAndroidActivity(void);

// The app driver as appWindow.ms reads it; the asset dir is bridgeAndroid.c's.
bool voidAndroidValid(void);
int voidAndroidWidth(void);
int voidAndroidHeight(void);
float voidAndroidScale(void);
uint32_t voidAndroidModifiers(void);
const char *voidAndroidAssetDir(void);
uint64_t voidAndroidFrameCount(void);
double voidAndroidFrameDuration(void);
// Finishes the activity, which the shell then destroys.
void voidAndroidRequestQuit(void);

#endif
