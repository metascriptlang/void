// A dylib for DYLD_INSERT_LIBRARIES that records every frame's events with timestamps (CACurrentMediaTime
// seconds, the clock of MTLCommandBuffer GPUStartTime) and writes them as TSV to $FT_OUT once FT_FRAMES
// (default 1500) drawables were acquired; frameTrace.py reads the file. Kinds:
//   ND_IN/ND_OUT nextDrawable entry and return        SEM    dispatch_semaphore_wait that blocked >= 20 us
//   COMMIT   MTLCommandBuffer commit (id = serial)    CB     completion: gpuStart gpuEnd kernelStart kernelEnd
//   PRESENT  drawable presented handler (presentedTime)
// Column 3 is 1 for the main thread. Same hooks for void and Bevy: wgpu also calls nextDrawable and commit.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

enum { ND_IN, ND_OUT, SEM, COMMIT, CB, PRESENT };
static const char *KIND[] = {"ND_IN", "ND_OUT", "SEM", "COMMIT", "CB", "PRESENT"};
typedef struct { double t; int kind; int main; long id; double a, b, c, d; } Event;
#define CAP (1 << 20)
static Event *s_events;
static _Atomic long s_n;
static _Atomic long s_frames;
static _Atomic long s_serial;
static IMP s_commit, s_nextDrawable;

static void record(int kind, double t, long id, double a, double b, double c, double d) {
	long i = atomic_fetch_add(&s_n, 1);
	if (i < CAP) s_events[i] = (Event){t, kind, pthread_main_np(), id, a, b, c, d};
}

static id traceNextDrawable(id self, SEL cmd) {
	record(ND_IN, CACurrentMediaTime(), 0, (double)clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1e9, 0, 0, 0);
	id drawable = ((id (*)(id, SEL))s_nextDrawable)(self, cmd);
	const double t = CACurrentMediaTime();
	record(ND_OUT, t, 0, 0, 0, 0, 0);
	if (drawable) {
		atomic_fetch_add(&s_frames, 1);
		[(id<CAMetalDrawable>)drawable addPresentedHandler:^(id<MTLDrawable> shown) {
			record(PRESENT, CACurrentMediaTime(), 0, shown.presentedTime, 0, 0, 0);
		}];
	}
	return drawable;
}

static void traceCommit(id self, SEL cmd) {
	const long serial = atomic_fetch_add(&s_serial, 1);
	record(COMMIT, CACurrentMediaTime(), serial, 0, 0, 0, 0);
	[(id<MTLCommandBuffer>)self addCompletedHandler:^(id<MTLCommandBuffer> done) {
		record(CB, CACurrentMediaTime(), serial, done.GPUStartTime, done.GPUEndTime, done.kernelStartTime, done.kernelEndTime);
	}];
	((void (*)(id, SEL))s_commit)(self, cmd);
}

static long traceSemaphoreWait(dispatch_semaphore_t sem, dispatch_time_t timeout) {
	const double t0 = CACurrentMediaTime();
	const long r = dispatch_semaphore_wait(sem, timeout);
	const double t1 = CACurrentMediaTime();
	if (t1 - t0 >= 20e-6) record(SEM, t1, 0, t1 - t0, 0, 0, 0);
	return r;
}
#define DYLD_INTERPOSE(replacement, replacee) \
	__attribute__((used)) static struct { const void *r; const void *e; } interpose_##replacee \
	__attribute__((section("__DATA,__interpose"))) = {(const void *)(unsigned long)&replacement, (const void *)(unsigned long)&replacee};
DYLD_INTERPOSE(traceSemaphoreWait, dispatch_semaphore_wait)

static void *dump(void *unused) {
	(void)unused;
	const long want = getenv("FT_FRAMES") ? atol(getenv("FT_FRAMES")) : 1500;
	while (atomic_load(&s_frames) < want) usleep(50000);
	usleep(300000);
	const char *path = getenv("FT_OUT") ? getenv("FT_OUT") : "frameTrace.tsv";
	FILE *f = fopen(path, "w");
	const long n = atomic_load(&s_n) < CAP ? atomic_load(&s_n) : CAP;
	for (long i = 0; i < n; i++) {
		const Event *e = &s_events[i];
		fprintf(f, "%s\t%.6f\t%d\t%ld\t%.6f\t%.6f\t%.6f\t%.6f\n", KIND[e->kind], e->t, e->main, e->id, e->a, e->b, e->c, e->d);
	}
	fclose(f);
	fprintf(stderr, "frameTrace: wrote %ld events to %s\n", n, path);
	exit(0);
	return NULL;
}

__attribute__((constructor)) static void traceLoad(void) {
	s_events = calloc(CAP, sizeof(Event));
	@autoreleasepool {
		Method next = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
		s_nextDrawable = method_setImplementation(next, (IMP)traceNextDrawable);
		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		id<MTLCommandQueue> queue = [device newCommandQueue];
		id<MTLCommandBuffer> buffer = [queue commandBuffer];
		Method commit = class_getInstanceMethod(object_getClass(buffer), @selector(commit));
		s_commit = method_setImplementation(commit, (IMP)traceCommit);
		[buffer commit];
		[buffer waitUntilCompleted];
		atomic_store(&s_n, 0);
		atomic_store(&s_serial, 0);
	}
	pthread_t thread;
	pthread_create(&thread, NULL, dump, NULL);
	pthread_detach(thread);
}
