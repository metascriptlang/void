#ifndef VOID_IMAGE_LOAD_H
#define VOID_IMAGE_LOAD_H

#include <stdint.h>

int32_t voidImageDecode(int32_t file, int32_t offset, int32_t length, const char *mime);
int32_t voidImageDecodeState(int32_t id);
void voidImageDrop(int32_t id);

#endif
