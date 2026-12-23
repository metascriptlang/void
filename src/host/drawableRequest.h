#ifndef VOID_DRAWABLE_REQUEST_H
#define VOID_DRAWABLE_REQUEST_H

// At most one drawable ahead of a CAMetalLayer, asked for off the main thread, because nextDrawable can block for
// a second and has no call that returns at once. A port of GPUI's gpui_platform_macos/src/drawable_request.rs (a923622).
void *voidDrawableRequestCreate(void *metalLayer);
void voidDrawableRequestRelease(void *request);
void voidDrawableRequestNext(void *request);
int voidDrawableRequestReady(void *request);
// The drawable for this frame, retained for the caller, or NULL while the layer has none to give.
void *voidDrawableRequestTake(void *request);

#endif
