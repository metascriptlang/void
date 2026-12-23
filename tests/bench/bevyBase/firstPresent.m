// A dylib for DYLD_INSERT_LIBRARIES that times a process's first frames the same way whichever engine drew them
// (docs/VOID2D.md row C1). For each of the first 240 drawables it prints, to stderr,
//   present k=<n> ms=<ms> work=<vertices> at=<s> shown=<s>
// ms runs from the process's start to the moment the frame was on the screen (MTLDrawable presentedTime), less the time
// this file's own constructor took. work is the vertices of every draw since the frame before, indices and instances
// counted, so a reader can tell a frame that shows the scene from a cleared one drawn while pipelines still compile:
// firstPresent.py takes the first frame at 90% of the steady count. at and shown are when the app presented the frame
// and when the display showed it, on CACurrentMediaTime's clock; gpuiParity/latency.py reads them. FP_FRAMES raises 240.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <libproc.h>
#include <stdatomic.h>
#include <sys/time.h>
#include <unistd.h>

static long s_frames = 240;
static _Atomic long s_work;
static _Atomic int s_frame;
static double s_startHost;
static double s_ownMs;
static char s_frameKey;
static IMP s_next, s_presentBuffer, s_presentSelf, s_draw, s_drawInstanced, s_drawBase, s_indexed, s_indexedInstanced, s_indexedBase;

static void took(id drawable) {
	if (objc_getAssociatedObject(drawable, &s_frameKey)) return;
	const int k = atomic_fetch_add(&s_frame, 1);
	const long work = atomic_exchange(&s_work, 0);
	objc_setAssociatedObject(drawable, &s_frameKey, @(k + 1), OBJC_ASSOCIATION_RETAIN);
	if (k >= s_frames) return;
	const double at = CACurrentMediaTime();
	[(id<MTLDrawable>)drawable addPresentedHandler:^(id<MTLDrawable> done) {
		if (done.presentedTime > 0.0) fprintf(stderr, "present k=%d ms=%.2f work=%ld at=%.6f shown=%.6f\n", k, (done.presentedTime - s_startHost) * 1000.0 - s_ownMs, work, at, done.presentedTime);
	}];
}
static id probeNext(id self, SEL cmd) {
	id drawable = ((id (*)(id, SEL))s_next)(self, cmd);
	if (drawable) objc_setAssociatedObject(drawable, &s_frameKey, nil, OBJC_ASSOCIATION_RETAIN);
	return drawable;
}
static void probePresentBuffer(id self, SEL cmd, id drawable) { took(drawable); ((void (*)(id, SEL, id))s_presentBuffer)(self, cmd, drawable); }
static void probePresentSelf(id self, SEL cmd) { took(self); ((void (*)(id, SEL))s_presentSelf)(self, cmd); }

#define COUNT(n) atomic_fetch_add(&s_work, (long)(n))
static void probeDraw(id self, SEL c, NSUInteger t, NSUInteger s, NSUInteger n) { COUNT(n); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger))s_draw)(self, c, t, s, n); }
static void probeDrawInstanced(id self, SEL c, NSUInteger t, NSUInteger s, NSUInteger n, NSUInteger i) { COUNT(n * i); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, NSUInteger))s_drawInstanced)(self, c, t, s, n, i); }
static void probeDrawBase(id self, SEL c, NSUInteger t, NSUInteger s, NSUInteger n, NSUInteger i, NSUInteger b) { COUNT(n * i); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, NSUInteger, NSUInteger))s_drawBase)(self, c, t, s, n, i, b); }
static void probeIndexed(id self, SEL c, NSUInteger t, NSUInteger n, NSUInteger k, id buffer, NSUInteger o) { COUNT(n); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger))s_indexed)(self, c, t, n, k, buffer, o); }
static void probeIndexedInstanced(id self, SEL c, NSUInteger t, NSUInteger n, NSUInteger k, id buffer, NSUInteger o, NSUInteger i) { COUNT(n * i); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger, NSUInteger))s_indexedInstanced)(self, c, t, n, k, buffer, o, i); }
static void probeIndexedBase(id self, SEL c, NSUInteger t, NSUInteger n, NSUInteger k, id buffer, NSUInteger o, NSUInteger i, NSInteger v, NSUInteger b) { COUNT(n * i); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger, NSUInteger, NSInteger, NSUInteger))s_indexedBase)(self, c, t, n, k, buffer, o, i, v, b); }

static IMP swap(Class of, SEL name, IMP to) {
	Method m = class_getInstanceMethod(of, name);
	return m ? method_setImplementation(m, to) : NULL;
}

__attribute__((constructor)) static void probeLoad(void) {
	const double entered = CACurrentMediaTime();
	const char *frames = getenv("FP_FRAMES");
	if (frames) s_frames = atol(frames);
	struct proc_bsdinfo info;
	struct timeval now;
	proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, sizeof info);
	gettimeofday(&now, NULL);
	const double age = (double)(now.tv_sec - (long)info.pbi_start_tvsec) + (double)((long)now.tv_usec - (long)info.pbi_start_tvusec) / 1e6;
	s_startHost = CACurrentMediaTime() - age;
	@autoreleasepool {
		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		MTLTextureDescriptor *shape = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:4 height:4 mipmapped:NO];
		shape.usage = MTLTextureUsageRenderTarget;
		MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
		pass.colorAttachments[0].texture = [device newTextureWithDescriptor:shape];
		id<MTLCommandBuffer> buffer = [[device newCommandQueue] commandBuffer];
		id<MTLRenderCommandEncoder> encoder = [buffer renderCommandEncoderWithDescriptor:pass];
		[encoder endEncoding];
		const Class e = object_getClass(encoder), b = object_getClass(buffer);
		s_draw = swap(e, @selector(drawPrimitives:vertexStart:vertexCount:), (IMP)probeDraw);
		s_drawInstanced = swap(e, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:), (IMP)probeDrawInstanced);
		s_drawBase = swap(e, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:), (IMP)probeDrawBase);
		s_indexed = swap(e, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:), (IMP)probeIndexed);
		s_indexedInstanced = swap(e, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:), (IMP)probeIndexedInstanced);
		s_indexedBase = swap(e, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:), (IMP)probeIndexedBase);
		s_presentBuffer = swap(b, @selector(presentDrawable:), (IMP)probePresentBuffer);
		s_next = swap([CAMetalLayer class], @selector(nextDrawable), (IMP)probeNext);
		Class drawable = NSClassFromString(@"CAMetalDrawable");
		if (drawable) s_presentSelf = swap(drawable, @selector(present), (IMP)probePresentSelf);
		fprintf(stderr, "firstPresent encoder=%s buffer=%s drawable=%s\n", class_getName(e), class_getName(b), drawable ? "yes" : "no");
	}
	s_ownMs = (CACurrentMediaTime() - entered) * 1000.0;
}
