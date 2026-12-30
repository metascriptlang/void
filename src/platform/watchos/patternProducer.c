// A test pattern: red, green, blue and white squares from the top left clockwise, lines one pixel
// wide in the middle, a square that follows the pointer and a bar as long as the crown has turned.

#include <stdlib.h>

#include "watchProducer.h"

typedef struct { int left, top, right, bottom; } Box;

static uint32_t *pixels;
static int width;
static int height;
static bool changed = true;
static int pointerX = -1;
static int pointerY = -1;
static bool pointerHeld;
static float crownTurned;

static uint32_t rgb(uint32_t red, uint32_t green, uint32_t blue) {
	return red | green << 8 | blue << 16 | 0xFF000000u;
}

static int clampTo(int value, int most) { return value < 0 ? 0 : value > most ? most : value; }

static void fill(Box box, uint32_t color) {
	for (int y = clampTo(box.top, height); y < clampTo(box.bottom, height); y++) {
		for (int x = clampTo(box.left, width); x < clampTo(box.right, width); x++) {
			pixels[y * width + x] = color;
		}
	}
}

static Box around(int x, int y, int half) { return (Box){ x - half, y - half, x + half, y + half }; }

void MsMain(void) {}

void voidWatchInit(int32_t widthPx, int32_t heightPx, float scale) {
	(void)scale;
	width = widthPx;
	height = heightPx;
	pixels = calloc((size_t)width * (size_t)height, sizeof *pixels);
	if (pixels == NULL) abort();
}

bool voidWatchFrame(double timeSeconds) {
	(void)timeSeconds;
	if (!changed) return false;
	changed = false;
	fill((Box){ 0, 0, width, height }, rgb(32, 32, 48));
	int inset = width / 5;
	fill(around(inset, inset, 30), rgb(255, 0, 0));
	fill(around(width - inset, inset, 30), rgb(0, 255, 0));
	fill(around(width - inset, height - inset, 30), rgb(0, 0, 255));
	fill(around(inset, height - inset, 30), rgb(255, 255, 255));
	for (int x = width / 4; x < width * 3 / 4; x += 2) {
		fill((Box){ x, height / 2 - 20, x + 1, height / 2 + 20 }, rgb(255, 255, 255));
	}
	int middle = width / 2;
	int turned = (int)crownTurned;
	fill((Box){ turned < 0 ? middle + turned : middle, height * 2 / 3, turned < 0 ? middle : middle + turned, height * 2 / 3 + 16 },
		rgb(255, 160, 0));
	if (pointerX >= 0) fill(around(pointerX, pointerY, 24), pointerHeld ? rgb(255, 0, 255) : rgb(0, 255, 255));
	return true;
}

const uint8_t *voidWatchPixels(void) { return (const uint8_t *)pixels; }
int32_t voidWatchStrideBytes(void) { return width * 4; }
void *voidWatchScene(void) { return NULL; }
void *voidWatchSceneEye(void) { return NULL; }

void voidWatchPointer(VoidWatchPointerPhase phase, float xPx, float yPx) {
	pointerHeld = phase == VOID_WATCH_POINTER_DOWN || phase == VOID_WATCH_POINTER_MOVE;
	if (phase != VOID_WATCH_POINTER_CANCEL) {
		pointerX = (int)xPx;
		pointerY = (int)yPx;
	}
	changed = true;
}

void voidWatchSafeArea(float topPx, float leftPx, float bottomPx, float rightPx) {
	(void)topPx;
	(void)leftPx;
	(void)bottomPx;
	(void)rightPx;
}

void voidWatchCrown(float delta) {
	crownTurned += delta;
	changed = true;
}
