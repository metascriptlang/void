#ifndef VOID_WATCH_METAL_SCREEN_H
#define VOID_WATCH_METAL_SCREEN_H

#include <CoreGraphics/CoreGraphics.h>
#include <stdint.h>

void voidWatchMetalSetup(int width, int height);

// What voidViewCreate takes on a watch, whose SDK has no layer to draw into: `show` gets each finished frame on the main
// thread, and never after voidViewDestroy. The pixels stay as they are until the image is released.
typedef struct {
	void (*show)(void *context, CGImageRef image);
	void *context;
} VoidWatchView;

int32_t voidWatchViewWidth(void);
int32_t voidWatchViewHeight(void);

#endif
