#pragma once
#include <stdint.h>

int32_t stbPngWidth(const uint8_t* bytes, int32_t length);
int32_t stbPngHeight(const uint8_t* bytes, int32_t length);
int32_t stbPngDecodeRgba(const uint8_t* bytes, int32_t length, uint8_t* out, int32_t outLength);
int32_t stbZlibDecodeLength(const uint8_t* bytes, int32_t length, int32_t initialSize);
