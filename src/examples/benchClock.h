#ifndef VOID_BENCH_CLOCK_H
#define VOID_BENCH_CLOCK_H

// CPU time in milliseconds since the first call, of the calling thread and of the whole process (a driver's
// own threads included); negative where the platform has no such clock.
double benchThreadCpuMs(void);
double benchProcessCpuMs(void);
// voidFrameWorkMs (src/host/bridge.h) where the host measures it, negative elsewhere.
double benchFrameWorkMs(void);

#endif
