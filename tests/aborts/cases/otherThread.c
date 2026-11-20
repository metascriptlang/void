#include "otherThread.h"

#include <stdio.h>
#include <stdlib.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
static DWORD WINAPI runClosure(LPVOID closure) {
	voidCallClosure(*(msClosure *)closure);
	return 0;
}
void onOtherThread(msClosure closure) {
	HANDLE thread = CreateThread(NULL, 0, runClosure, &closure, 0, NULL);
	if (thread == NULL) {
		fprintf(stderr, "CreateThread failed with error %lu\n", GetLastError());
		abort();
	}
	WaitForSingleObject(thread, INFINITE);
	CloseHandle(thread);
}
#else
#include <pthread.h>
static void *runClosure(void *closure) {
	voidCallClosure(*(msClosure *)closure);
	return NULL;
}
void onOtherThread(msClosure closure) {
	pthread_t thread;
	if (pthread_create(&thread, NULL, runClosure, &closure) != 0) {
		fprintf(stderr, "pthread_create failed\n");
		abort();
	}
	pthread_join(thread, NULL);
}
#endif
