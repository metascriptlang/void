#include "benchClock.h"

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <intrin.h>
#include <stdint.h>
#include "../host/bridge.h"

// Cycle counters tick at the TSC's rate, which QueryPerformanceCounter over a 2 ms spin measures to 1 in 20000.
static double msPerCycle(void) {
	static double rate;
	if (rate != 0.0) return rate;
	LARGE_INTEGER frequency, started, now;
	QueryPerformanceFrequency(&frequency);
	QueryPerformanceCounter(&started);
	const uint64_t startedTsc = __rdtsc();
	do { QueryPerformanceCounter(&now); } while ((now.QuadPart - started.QuadPart) * 500 < frequency.QuadPart);
	rate = (double)(now.QuadPart - started.QuadPart) * 1000.0 / (double)frequency.QuadPart / (double)(__rdtsc() - startedTsc);
	return rate;
}

double benchThreadCpuMs(void) {
	const double rate = msPerCycle();
	ULONG64 cycles;
	if (!QueryThreadCycleTime(GetCurrentThread(), &cycles)) return -1.0;
	return (double)cycles * rate;
}

double benchProcessCpuMs(void) {
	const double rate = msPerCycle();
	ULONG64 cycles;
	if (!QueryProcessCycleTime(GetCurrentProcess(), &cycles)) return -1.0;
	return (double)cycles * rate;
}

double benchFrameWorkMs(void) { return voidFrameWorkMs(); }

#elif defined(__EMSCRIPTEN__)

// emscripten's CPU-time clocks return time since start, not CPU, so the browser reports none.
double benchThreadCpuMs(void) { return -1.0; }
double benchProcessCpuMs(void) { return -1.0; }
double benchFrameWorkMs(void) { return -1.0; }

#else
#include <time.h>

static double cpuMs(clockid_t clock) {
	struct timespec ts;
	if (clock_gettime(clock, &ts) != 0) return -1.0;
	return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

double benchThreadCpuMs(void) { return cpuMs(CLOCK_THREAD_CPUTIME_ID); }
double benchProcessCpuMs(void) { return cpuMs(CLOCK_PROCESS_CPUTIME_ID); }
double benchFrameWorkMs(void) { return -1.0; }

#endif
