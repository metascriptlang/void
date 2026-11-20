#include "threadId.h"

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
uint64_t voidThreadId(void) { return (uint64_t)GetCurrentThreadId(); }
#else
#include <pthread.h>
uint64_t voidThreadId(void) { return (uint64_t)(uintptr_t)pthread_self(); }
#endif
