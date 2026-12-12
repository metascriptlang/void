#pragma once
#include <stdint.h>

void *metalSystemDevice(void);
int32_t metalReadback(
	void *queue,
	void *texture,
	int32_t level,
	int32_t slice,
	int32_t plane,
	void *pixels,
	int32_t width,
	int32_t height,
	int32_t bytesPerPixel);
int32_t metalLabel(void *object, void *text, int32_t capacity);
int32_t metalStorageMode(void *texture);
void metalTrackCommandBuffer(void *commandBuffer);
int32_t metalTrackedCommandBuffers(void);
