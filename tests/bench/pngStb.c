#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
#define STBI_NO_STDIO
#include "../../deps/stb/stb_image.h"
#include <string.h>
#include "pngStb.h"

int32_t stbPngWidth(const uint8_t* bytes, int32_t length) {
	int w = 0, h = 0, n = 0;
	return stbi_info_from_memory(bytes, length, &w, &h, &n) ? w : -1;
}

int32_t stbPngHeight(const uint8_t* bytes, int32_t length) {
	int w = 0, h = 0, n = 0;
	return stbi_info_from_memory(bytes, length, &w, &h, &n) ? h : -1;
}

int32_t stbPngDecodeRgba(const uint8_t* bytes, int32_t length, uint8_t* out, int32_t outLength) {
	int w = 0, h = 0, n = 0;
	stbi_uc* pixels = stbi_load_from_memory(bytes, length, &w, &h, &n, 4);
	if (pixels == NULL) return 0;
	int32_t ok = w * h * 4 == outLength;
	if (ok) memcpy(out, pixels, (size_t)outLength);
	stbi_image_free(pixels);
	return ok;
}

int32_t stbZlibDecodeLength(const uint8_t* bytes, int32_t length, int32_t initialSize) {
	int outLength = 0;
	char* out = stbi_zlib_decode_malloc_guesssize_headerflag((const char*)bytes, length, initialSize,
		&outLength, 1);
	if (out == NULL) return -1;
	STBI_FREE(out);
	return outLength;
}
