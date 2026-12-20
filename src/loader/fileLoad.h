#ifndef VOID_FILE_LOAD_H
#define VOID_FILE_LOAD_H

#include <stdint.h>

int32_t voidFileStart(const char *url, int32_t queued, int32_t inFlight);
void voidFileHurry(int32_t id);
int32_t voidFileState(int32_t id);
int32_t voidFileHttpStatus(int32_t id);
int32_t voidFileSize(int32_t id);
void voidFileCopy(int32_t id, uint8_t *bytes);
void voidFileDrop(int32_t id);

#endif
