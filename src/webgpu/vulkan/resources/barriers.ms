import { vulkanBarrierFlush, vulkanBarrierImage, vulkanQueueStream } from "../vulkan.h";
import { closeAhead, recordAhead } from "../queue";
import { ResourceError, VULKAN_OK, checked, failure } from "../status";
import { StateTracker, cleared, endPass } from "../tracker";
import { VulkanResources } from "./state";

export function flush(ref r: VulkanResources): Result<void, ResourceError> {
	return flushTracker(r.tracker);
}

export function flushTracker(ref t: StateTracker): Result<void, ResourceError> {
	if (!t.pending()) { return Result.ok(null); }
	for (const barrier of t.images) {
		const code = vulkanBarrierImage(
			barrier.image,
			barrier.mip,
			barrier.aspect,
			barrier.sourceAccess,
			barrier.targetAccess,
			barrier.oldLayout,
			barrier.newLayout,
		);
		if (code != VULKAN_OK) {
			cleared(t);
			return Result.err(failure(code));
		}
	}
	const code = vulkanBarrierFlush(t.sourceStages, t.targetStages, t.sourceAccess, t.targetAccess);
	cleared(t);
	return checked(code);
}

export function flushAhead(ref r: VulkanResources): Result<void, ResourceError> {
	recordAhead(r.commandQueue);
	const flushed = flush(r);
	const closed = checked(closeAhead(r.commandQueue));
	return flushed.ok ? closed : flushed;
}

export function queued(ref r: VulkanResources, recorded: Result<void, ResourceError>): Result<void, ResourceError> {
	let flushed = recorded;
	if (recorded.ok) {
		endPass(r.queue);
		flushed = flushTracker(r.queue);
	} else {
		cleared(r.queue);
	}
	const switched = checked(vulkanQueueStream(0));
	if (!flushed.ok) { return flushed; }
	return switched;
}
