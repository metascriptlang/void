#ifndef VOID_PAGE_MEMORY_CHECK_H
#define VOID_PAGE_MEMORY_CHECK_H

#include <stdint.h>

// Counts, from here on, what each GPUDevice of the page makes and has not destroyed.
void voidPageWatch(void);
// What is alive under `label`: textures, buffers and query sets.
int32_t voidPageAlive(const char *label);
// The page's own attachments, which take no label, and those of them that hold depth.
int32_t voidPageAttachments(void);
int32_t voidPageDepths(void);
// Passes that wrote back samples they had resolved.
int32_t voidPageSamplesStored(void);
int32_t voidPageErrors(void);
void voidPageResize(int32_t width, int32_t height);

#endif
