#ifndef VOID_IMAGE_LOAD_H
#define VOID_IMAGE_LOAD_H

#include <stdint.h>

int32_t voidImageLoadStart(const char *url, int32_t queued, int32_t inFlight);
void voidImageLoadPromote(int32_t id);
int32_t voidImageLoadState(int32_t id);
int32_t voidImageLoadHttpStatus(int32_t id);
void voidImageLoadForget(int32_t id);

#endif
