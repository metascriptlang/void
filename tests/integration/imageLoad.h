#ifndef VOID_IMAGE_LOAD_CHECK_H
#define VOID_IMAGE_LOAD_CHECK_H

#include <stdint.h>

void voidCheckCountFetches(void);
int32_t voidCheckFetchCount(const char *url);
void voidCheckHoldFetch(const char *url);
void voidCheckLetFetchGo(void);

#endif
