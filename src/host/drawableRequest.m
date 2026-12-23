#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

#include "drawableRequest.h"

#if !__has_feature(objc_arc)
#error "drawableRequest.m is written for ARC"
#endif

typedef enum { IDLE, QUEUED, ACQUIRING, COMPLETE } RequestState;

// How long a frame waits for its drawable, and the seconds between two skipped ticks: at first, and at most
// (docs/EMBED.md "Frame admission").
static const NSTimeInterval DRAWABLE_WAIT = 0.004;
static const CFTimeInterval FIRST_PAUSE = 0.25;
static const CFTimeInterval LONGEST_PAUSE = 64;

@interface VoidDrawableRequest : NSObject {
@public
	CAMetalLayer *layer;
	dispatch_queue_t worker;
	NSCondition *changed;
	RequestState state;
	CGSize size;
	id<CAMetalDrawable> drawable;
	CFTimeInterval skipAgainAt;
	CFTimeInterval pause;
}
@end

@implementation VoidDrawableRequest

- (void)acquire {
	[changed lock];
	const BOOL wanted = state == QUEUED;
	if (wanted) state = ACQUIRING;
	[changed unlock];
	if (!wanted) return;
	id<CAMetalDrawable> next = [layer nextDrawable];
	[changed lock];
	drawable = next;
	state = COMPLETE;
	[changed signal];
	[changed unlock];
}

- (void)queueLocked {
	state = QUEUED;
	size = layer.drawableSize;
	dispatch_async(worker, ^{
		@autoreleasepool { [self acquire]; }
	});
}

- (BOOL)resizedLocked { return state != IDLE && !CGSizeEqualToSize(size, layer.drawableSize); }

// A tick that finds no drawable has one frame too many queued, which only a skipped tick takes out again: Chromium's
// ShouldRecoverImplLatency (cc/scheduler/scheduler.cc:780 @60.0.3112.113), which skips when its estimates say the frame
// after will keep up. Here a queue that fills again before the pause has passed twice makes the next pause twice as long.
- (BOOL)skipsToDrainLocked {
	const CFTimeInterval now = CACurrentMediaTime();
	if (now < skipAgainAt) return NO;
	pause = now < skipAgainAt + pause ? MIN(pause * 2, LONGEST_PAUSE) : FIRST_PAUSE;
	skipAgainAt = now + pause;
	return YES;
}

// A resized layer needs its new size in this refresh, so that frame waits for the layer as it did before.
- (BOOL)readyLocked {
	if ([self resizedLocked]) return YES;
	if (state == IDLE) [self queueLocked];
	else if (state != COMPLETE && [self skipsToDrainLocked]) return NO;
	NSDate *until = [NSDate dateWithTimeIntervalSinceNow:DRAWABLE_WAIT];
	while (state != COMPLETE && [changed waitUntilDate:until]) {}
	return state == COMPLETE;
}

- (id<CAMetalDrawable>)take {
	[changed lock];
	const BOOL ready = [self readyLocked];
	const BOOL resized = [self resizedLocked];
	while (resized && state == ACQUIRING) [changed wait];
	id<CAMetalDrawable> next = drawable;
	const BOOL failed = state == COMPLETE && next == nil;
	if (ready) {
		drawable = nil;
		state = IDLE;
	}
	[changed unlock];
	if (!ready || failed) return nil;
	const CGSize now = layer.drawableSize;
	if (next != nil && next.texture.width == (NSUInteger)now.width && next.texture.height == (NSUInteger)now.height) return next;
	next = nil;
	return [layer nextDrawable];
}

@end

void *voidDrawableRequestCreate(void *metalLayer) {
	VoidDrawableRequest *r = [VoidDrawableRequest new];
	r->layer = (__bridge CAMetalLayer *)metalLayer;
	r->worker = dispatch_queue_create("void-metal-drawable",
		dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
	r->changed = [NSCondition new];
	return (void *)CFBridgingRetain(r);
}

void voidDrawableRequestRelease(void *request) {
	if (request) CFRelease(request);
}

void voidDrawableRequestNext(void *request) {
	VoidDrawableRequest *r = (__bridge VoidDrawableRequest *)request;
	[r->changed lock];
	if (r->state == IDLE) [r queueLocked];
	[r->changed unlock];
}

int voidDrawableRequestReady(void *request) {
	VoidDrawableRequest *r = (__bridge VoidDrawableRequest *)request;
	[r->changed lock];
	const BOOL ready = [r readyLocked];
	[r->changed unlock];
	return ready;
}

void *voidDrawableRequestTake(void *request) {
	return (void *)CFBridgingRetain([(__bridge VoidDrawableRequest *)request take]);
}
