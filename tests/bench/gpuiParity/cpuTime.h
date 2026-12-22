#pragma once
#include <stdint.h>
/* Own-process CPU time (user+system, all threads) in nanoseconds: clock_gettime(CLOCK_PROCESS_CPUTIME_ID).
   Not cycles: the Windows harness read QueryProcessCycleTime; this macOS one reads ns. */
uint64_t processCpuNs(void);
/* This process's core cycles and instructions so far, macOS only. CPU time follows the clock and the core kind the
   system picks: the same frame read 1 ms and 3 ms in one run on an M1 Max. Instructions do not. */
uint64_t processCycles(void);
uint64_t processInstructions(void);
