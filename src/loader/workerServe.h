#ifndef VOID_WORKER_SERVE_H
#define VOID_WORKER_SERVE_H

#include <stdint.h>

// Tells the page which codecs this program has and waits for jobs; does not return. Each job runs the
// program's voidWork, which reads the numbers and the parts it was sent.
void voidServe(const char *codecs);
double voidAskedNumber(int32_t at);
int32_t voidAskedParts(void);
int32_t voidAskedSize(int32_t part);
void voidAskedTake(int32_t part, uint8_t *to);
// The answer: bytes as often as there are some, then the numbers, which send it.
void voidGive(const uint8_t *from, int32_t size);
void voidAnswer(const double *numbers, int32_t count);

#endif
