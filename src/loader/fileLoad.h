#ifndef VOID_FILE_LOAD_H
#define VOID_FILE_LOAD_H

#include <stdint.h>

int32_t voidFileStart(const char *url, int32_t queued, int32_t inFlight, int32_t retries, int32_t retryDelay, int32_t revalidate, const char *headers, const char *credentials, int32_t timeout);
void voidFileHurry(int32_t id);
int32_t voidFileState(int32_t id);
int32_t voidFileHttpStatus(int32_t id);
double voidFileProgress(int32_t id);
int32_t voidFileSize(int32_t id);
void voidFileCopy(int32_t id, uint8_t *bytes);
void voidFileDrop(int32_t id);
void voidFilesKeep(const char *name, double maxBytes);
void voidFilesClear(void);
int32_t voidFilesClearing(void);
const char *voidObjectUrlMake(const uint8_t *bytes, int32_t size);
void voidObjectUrlRevoke(const char *url);

#endif
