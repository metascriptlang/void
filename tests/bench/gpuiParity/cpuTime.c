#include "cpuTime.h"
#include <time.h>
#ifndef __APPLE__
double hostSeconds(void) { return 0.0; }
#endif
uint64_t processCpuNs(void) {
	struct timespec ts;
	if (clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts) != 0) return 0;
	return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

#ifdef __APPLE__
#include <libproc.h>
#include <unistd.h>

static struct rusage_info_v4 processUsage(void) {
	struct rusage_info_v4 usage = {0};
	proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&usage);
	return usage;
}

uint64_t processCycles(void) { return processUsage().ri_cycles; }
uint64_t processInstructions(void) { return processUsage().ri_instructions; }
double hostSeconds(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
#elif defined(_WIN32)
#include <windows.h>

uint64_t processCycles(void) {
	ULONG64 cycles = 0;
	QueryProcessCycleTime(GetCurrentProcess(), &cycles);
	return cycles;
}
uint64_t processInstructions(void) { return 0; }
#else
uint64_t processCycles(void) { return 0; }
uint64_t processInstructions(void) { return 0; }
#endif
