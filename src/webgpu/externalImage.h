#ifndef VOID_EXTERNAL_IMAGE_H
#define VOID_EXTERNAL_IMAGE_H

#include <stdint.h>

int32_t voidExternalImageLive(int32_t id);
int32_t voidExternalImageWidth(int32_t id);
int32_t voidExternalImageHeight(int32_t id);
void voidExternalImageClose(int32_t id);
void voidExternalImageCopyWgpu(int32_t id, void *queue, void *texture, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height);
void voidExternalImageCopyGl(int32_t id, int32_t target, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height, int32_t format, int32_t type);

#endif
