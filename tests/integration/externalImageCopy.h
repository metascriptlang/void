#ifndef VOID_EXTERNAL_IMAGE_COPY_CHECK_H
#define VOID_EXTERNAL_IMAGE_COPY_CHECK_H

#include <stdint.h>

void voidCheckWatchTextures(void);
void voidCheckMakeBitmap(int32_t id);
int32_t voidCheckBitmapState(int32_t id);
void voidCheckReadWgpu(const char *label);
void voidCheckExit(int32_t code);

#endif
