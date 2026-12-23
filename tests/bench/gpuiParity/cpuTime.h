#pragma once
#include <stdint.h>
/* Own-process CPU time (user+system, all threads) in nanoseconds: clock_gettime(CLOCK_PROCESS_CPUTIME_ID).
   On Windows it steps by 15.6 ms, so a frame reads 0 or 15.6: compare cycles there. */
uint64_t processCpuNs(void);
/* This process's core cycles and instructions so far; Windows counts cycles only, Linux neither. CPU time follows the clock and the core kind the
   system picks: the same frame read 1 ms and 3 ms in one run on an M1 Max. Instructions do not. */
uint64_t processCycles(void);
uint64_t processInstructions(void);
/* Now on the clock MTLDrawable's presentedTime uses, in seconds; 0 off macOS. */
double hostSeconds(void);
