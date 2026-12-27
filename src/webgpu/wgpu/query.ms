import {
	GPUBuffer,
	GPUPassTimestampWrites,
	GPUQuerySet,
	GPUQuerySetDescriptor,
	labelOf,
	labelText,
} from "../types.ms";
import { bufferRecords, put, querySetRecords, slotIndex, vacate } from "../pool.ms";
import { buffers } from "./buffer";
import { destroyQuerySetAfterSubmit } from "./queue";
import { stop } from "./stop";
import { WgQuerySetImpl, wgCreateQuerySet, wgResolveQuerySet } from "./wgpu.h";

export const NO_QUERY_SET = null as unknown as Ptr<WgQuerySetImpl>;

struct QuerySetSlot {
	native: Ptr<WgQuerySetImpl>;
}

export let querySets: Vec<QuerySetSlot> = [{}];

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const kind: string = descriptor.type ?? "";
	const timestamp = kind == "timestamp";
	const native = wgCreateQuerySet(
		timestamp ? 1 : 0,
		descriptor.count,
		labelText(descriptor.label),
	);
	if (native == null) {
		stop(`wgpuDeviceCreateQuerySet failed for ${labelOf(descriptor.label)}`);
	}
	const slot: QuerySetSlot = {
		native: native,
	};
	put(querySets, id, slot);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	destroyQuerySetAfterSubmit(querySets[querySetRecords.slotIndex(querySet.id)].native);
	vacate(querySets, querySet.id);
}

export function timestampNative(writes: GPUPassTimestampWrites): Ptr<WgQuerySetImpl> {
	if (writes.querySet.id == 0) { return NO_QUERY_SET; }
	return querySets[querySetRecords.slotIndex(writes.querySet.id)].native;
}

export function resolveQuerySet(
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	const q = querySetRecords.slotIndex(querySet.id);
	const b = bufferRecords.slotIndex(destination.id);
	const bytes = (queryCount as int64) * 8;
	wgResolveQuerySet(
		querySets[q].native,
		firstQuery,
		queryCount,
		buffers[b].native,
		destinationOffset,
	);
}
