#ifndef VOID_WATCH_PRODUCER_H
#define VOID_WATCH_PRODUCER_H

#include <stdbool.h>
#include <stdint.h>

// What draws a watch app's pixels, behind the SwiftUI shell (watchApp.swift). Every call comes
// on the main thread. MsMain runs the program's top level and comes first, voidWatchInit second,
// each once; msc defines MsMain in a library. Coordinates are pixels from the top left corner.
void MsMain(void);
void voidWatchInit(int32_t widthPx, int32_t heightPx, float scale);

// False when the pixels are those of the last call: the shell then hands SwiftUI nothing.
bool voidWatchFrame(double timeSeconds);

// Premultiplied sRGB, bytes in R G B A order, top row first. Read before the next voidWatchFrame.
const uint8_t *voidWatchPixels(void);
int32_t voidWatchStrideBytes(void);

// The SCNScene that shows the frame and the SCNNode of its camera, for a program that draws with
// SceneKit; NULL for one that leaves pixels.
void *voidWatchScene(void);
void *voidWatchSceneEye(void);

typedef enum {
	VOID_WATCH_POINTER_DOWN,
	VOID_WATCH_POINTER_MOVE,
	VOID_WATCH_POINTER_UP,
	VOID_WATCH_POINTER_CANCEL,
} VoidWatchPointerPhase;

void voidWatchPointer(VoidWatchPointerPhase phase, float xPx, float yPx);

// What the system clock and the screen's corners cover, in pixels from each edge.
void voidWatchSafeArea(float topPx, float leftPx, float bottomPx, float rightPx);

// Positive scrolls towards the top. A turn adds up to 160 to 260 by its speed, as measured on the
// 46mm simulator, whose screen is 248 points high.
void voidWatchCrown(float delta);

#endif
