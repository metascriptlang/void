// A dylib for DYLD_INSERT_LIBRARIES that measures one process the same way whichever engine drew
// it (docs/VOID2D.md "Bevy baseline"): once a second it prints, to stderr,
//   probe t=<s> frames=<n> cpu_ms=<ms> gpu_ms=<ms> busy_ms=<ms> cbs=<n> drawable=<w>x<h> peak_mb=<mb>
// all cumulative since load (peak_mb is the process's peak phys_footprint, TASK_VM_INFO ledger_phys_footprint_peak). frames counts CAMetalLayer nextDrawable calls (one a presented frame
// in void and in wgpu); cpu_ms is getrusage RUSAGE_SELF user+system over every thread, so time a
// thread spends blocked in the present wait is not in it; gpu_ms sums GPUEndTime - GPUStartTime
// over every committed command buffer, a span that includes any wait for the drawable inside the
// GPU timeline; busy_ms counts each instant once (a buffer's span from the later of its start and the
// previous buffer's end), which is what a GPU-bound frame costs. tests/bench/bevyBase/summary.awk turns the lines into per-frame medians.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/resource.h>
#include <unistd.h>

static _Atomic long s_frames;
static _Atomic long s_cbs;
static _Atomic long s_gpuNs;
static _Atomic long s_busyNs;
static pthread_mutex_t s_busyLock = PTHREAD_MUTEX_INITIALIZER;
static double s_lastEnd;
static _Atomic long s_width, s_height;
static IMP s_commit;
static IMP s_nextDrawable;

static id probeNextDrawable(id self, SEL cmd) {
	id drawable = ((id (*)(id, SEL))s_nextDrawable)(self, cmd);
	if (drawable) {
		atomic_fetch_add(&s_frames, 1);
		id<MTLTexture> texture = [(id<CAMetalDrawable>)drawable texture];
		atomic_store(&s_width, (long)texture.width);
		atomic_store(&s_height, (long)texture.height);
	}
	return drawable;
}

static void probeCommit(id self, SEL cmd) {
	[(id<MTLCommandBuffer>)self addCompletedHandler:^(id<MTLCommandBuffer> done) {
		const double span = done.GPUEndTime - done.GPUStartTime;
		if (span > 0.0) atomic_fetch_add(&s_gpuNs, (long)(span * 1e9));
		pthread_mutex_lock(&s_busyLock);
		const double from = done.GPUStartTime > s_lastEnd ? done.GPUStartTime : s_lastEnd;
		if (done.GPUEndTime > from) atomic_fetch_add(&s_busyNs, (long)((done.GPUEndTime - from) * 1e9));
		if (done.GPUEndTime > s_lastEnd) s_lastEnd = done.GPUEndTime;
		pthread_mutex_unlock(&s_busyLock);
		atomic_fetch_add(&s_cbs, 1);
	}];
	((void (*)(id, SEL))s_commit)(self, cmd);
}

static double cpuMs(void) {
	struct rusage usage;
	getrusage(RUSAGE_SELF, &usage);
	return (double)(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000.0 +
		(double)(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000.0;
}

static double peakFootprintMb(void) {
	task_vm_info_data_t info;
	mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
	if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return -1.0;
	return (double)info.ledger_phys_footprint_peak / (1024.0 * 1024.0);
}

static void *report(void *unused) {
	(void)unused;
	for (int second = 1;; second++) {
		sleep(1);
		fprintf(stderr, "probe t=%d frames=%ld cpu_ms=%.3f gpu_ms=%.3f busy_ms=%.3f cbs=%ld drawable=%ldx%ld peak_mb=%.1f\n", second,
			atomic_load(&s_frames), cpuMs(), (double)atomic_load(&s_gpuNs) / 1e6,
			(double)atomic_load(&s_busyNs) / 1e6, atomic_load(&s_cbs),
			atomic_load(&s_width), atomic_load(&s_height), peakFootprintMb());
	}
	return NULL;
}

__attribute__((constructor)) static void probeLoad(void) {
	@autoreleasepool {
		Method next = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
		s_nextDrawable = method_setImplementation(next, (IMP)probeNextDrawable);
		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		id<MTLCommandQueue> queue = [device newCommandQueue];
		id<MTLCommandBuffer> buffer = [queue commandBuffer];
		Method commit = class_getInstanceMethod(object_getClass(buffer), @selector(commit));
		s_commit = method_setImplementation(commit, (IMP)probeCommit);
		[buffer commit];
		[buffer waitUntilCompleted];
		atomic_store(&s_cbs, 0);
		atomic_store(&s_gpuNs, 0);
		atomic_store(&s_busyNs, 0);
		s_lastEnd = 0.0;
	}
	pthread_t thread;
	pthread_create(&thread, NULL, report, NULL);
	pthread_detach(thread);
}
