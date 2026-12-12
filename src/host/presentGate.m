#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>

#include <stdatomic.h>
#include <TargetConditionals.h>

#include "presentGate.h"
#include "metalSurface.h"

@interface VoidPresentGate : NSObject {
@public
	atomic_int pending;
	int cap;
}
@end

@implementation VoidPresentGate
@end

void *voidPresentGateCreate(void *metalLayer) {
	CAMetalLayer *layer = (__bridge CAMetalLayer *)metalLayer;
	layer.maximumDrawableCount = VOID_DRAWABLE_COUNT;
	VoidPresentGate *gate = [VoidPresentGate new];
	atomic_init(&gate->pending, 0);
	gate->cap = (int)layer.maximumDrawableCount;
	return (void *)CFBridgingRetain(gate);
}

void voidPresentGateRelease(void *gate) {
	if (gate) CFRelease(gate);
}

#if TARGET_OS_SIMULATOR
static const bool VOID_SIMULATOR_DRAWABLE_HAS_NO_PRESENTED_HANDLER = true;

int voidPresentGateAdmits(void *gate) {
	(void)gate;
	return VOID_SIMULATOR_DRAWABLE_HAS_NO_PRESENTED_HANDLER;
}

void voidPresentGateTrack(void *gate, void *drawable) {
	(void)gate;
	(void)drawable;
}
#else
int voidPresentGateAdmits(void *gate) {
	VoidPresentGate *g = (__bridge VoidPresentGate *)gate;
	return atomic_load(&g->pending) < g->cap;
}

void voidPresentGateTrack(void *gate, void *drawable) {
	VoidPresentGate *g = (__bridge VoidPresentGate *)gate;
	atomic_fetch_add(&g->pending, 1);
	[(__bridge id<MTLDrawable>)drawable addPresentedHandler:^(id<MTLDrawable> shown) {
		(void)shown;
		atomic_fetch_sub(&g->pending, 1);
	}];
}
#endif
