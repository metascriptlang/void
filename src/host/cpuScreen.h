// The screen of a CPU build (-d:voidCpu), which each window driver copies into what its system shows:
// an IOSurface on macOS, a DIB section on Windows, an XImage on X11.
#ifndef VOID_CPU_SCREEN_H
#define VOID_CPU_SCREEN_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "../gpu/door.h"

void voidFail(const char *fmt, ...);

// B, G, R, A rows of voidCpuScreenWidth() texels, top row first, as the last frame left them, until the
// next frame starts; NULL before the first screen pass.
const uint8_t *voidCpuScreenTexels(void);
int32_t voidCpuScreenWidth(void);
int32_t voidCpuScreenHeight(void);

static inline void voidCpuDoorSetup(void) {
	doorSetup(NULL, NULL, DOOR_PIXEL_FORMAT_BGRA8, DOOR_PIXEL_FORMAT_DEPTH, 1);
	if (!doorValid()) voidFail("doorSetup on the CPU device failed");
}

static inline void voidCpuCopyScreen(uint8_t *to, size_t stride) {
	const uint8_t *from = voidCpuScreenTexels();
	const size_t row = (size_t)voidCpuScreenWidth() * 4;
	for (int y = 0; y < voidCpuScreenHeight(); y++) memcpy(to + (size_t)y * stride, from + (size_t)y * row, row);
}

#endif
