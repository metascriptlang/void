#ifndef VOID_EMBEDDED_H
#define VOID_EMBEDDED_H

#include <stdint.h>

void voidEmbeddedAdd(const char *url, const uint8_t *bytes, int32_t size);
int32_t voidEmbeddedSize(const char *url);
const uint8_t *voidEmbeddedBytes(const char *url);
void voidEmbeddedCopy(const char *url, uint8_t *bytes);

#endif
