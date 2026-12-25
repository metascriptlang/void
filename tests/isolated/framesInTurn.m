#import <Metal/Metal.h>

#include "framesInTurn.h"

#if __has_feature(objc_arc)
#error "framesInTurn.m keeps command buffers by hand and must be compiled without ARC"
#endif

static id<MTLCommandBuffer> s_kept[2];

void framesInTurnKeep(int32_t index, void *commandBuffer) {
	[s_kept[index] release];
	s_kept[index] = [(id<MTLCommandBuffer>)commandBuffer retain];
}

double framesInTurnGap(void) {
	[s_kept[0] waitUntilCompleted];
	[s_kept[1] waitUntilCompleted];
	return s_kept[1].GPUStartTime - s_kept[0].GPUEndTime;
}
