import * as backend from "./backend";
import {
	GPUBuffer,
	GPUCommandEncoder,
	GPUDevice,
	GPUQuerySet,
	GPUQuerySetDescriptor,
} from "../types.ms";
import { has } from "../types/deviceInfo.ms";
import {
	cachedFeatures,
	checkedOutsidePass,
	checkedQuerySet,
	checkedResolveQueries,
	markBufferUsed,
} from "../validate.ms";
import { allocate, free, querySetRecords, store } from "../pool.ms";
import { useDevice } from "./deviceThread";

when (
	!voidDummy && !voidCpu &&
	!js &&
	(voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))
) {
	import { convertTimestamps } from "./timestamps";
}

@inline export function createQuerySet(
	this self: GPUDevice,
	descriptor: GPUQuerySetDescriptor,
): GPUQuerySet {
	useDevice("GPUDevice.createQuerySet");
	defer backend.endUse();
	checkedQuerySet(descriptor, cachedFeatures().has("timestamp-query"));
	const id = allocate(querySetRecords);
	const kind: string = descriptor.type ?? "";
	store(querySetRecords, {
		id: id,
		timestamp: kind == "timestamp",
		count: descriptor.count,
		state: new Array(descriptor.count),
		usedPass: new Array(descriptor.count),
	});
	backend.createQuerySet(id, descriptor);
	return { id: id };
}

@inline export function destroy(this self: GPUQuerySet): void {
	useDevice("GPUQuerySet.destroy");
	defer backend.endUse();
	backend.destroyQuerySet(self);
	free(querySetRecords, self.id);
}

// Writes uint64 nanoseconds (timestamp) or samples passed (occlusion) per query; GL blocks until
// the GPU has them, Metal, D3D12 and Vulkan record it.
@inline export function resolveQuerySet(
	this self: GPUCommandEncoder,
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("resolveQuerySet");
	checkedResolveQueries(querySet.id, firstQuery, queryCount, destination.id, destinationOffset);
	if (queryCount == 0) { return; }
	markBufferUsed(destination.id);
	backend.resolveQuerySet(querySet, firstQuery, queryCount, destination, destinationOffset);
	when (
		!voidDummy && !voidCpu &&
		!js &&
		(voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))
	) {
		if (querySetRecords.record(querySet.id).timestamp && backend.timestampPeriod() != 1.0) {
			convertTimestamps(self, queryCount, destination, destinationOffset);
		}
	}
}
