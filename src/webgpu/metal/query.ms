import { GPUBuffer, GPUQuerySet, GPUQuerySetDescriptor, labelOf, labelText } from "../types.ms";
import { bufferRecords, put, querySetRecords, slotIndex, vacate } from "../pool.ms";
import { occlusionQueryIndex } from "../validate.ms";
import { NO_BUFFER, useBuffer } from "./buffer";
import { device } from "./device";
import { beginFrame, commandBuffer, encoder } from "./frame";
import { stop } from "./stop";
import {
	MtlBufferImpl,
	MtlSampleBufferImpl,
	mtlBlitBufferToBuffer,
	mtlErrorLog,
	mtlNewMappableBuffer,
	mtlNewSampleBuffer,
	mtlReleaseBuffer,
	mtlReleaseSampleBuffer,
	mtlResolveCounters,
	mtlSetLabel,
	mtlSetVisibility,
} from "./metal.h";

const QUERY_BYTES = 8;
const NO_SAMPLE_BUFFER = null as unknown as Ptr<MtlSampleBufferImpl>;

struct QuerySetSlot {
	samples: Ptr<MtlSampleBufferImpl>;
	visibility: Ptr<MtlBufferImpl>;
}

export let querySets: Vec<QuerySetSlot> = [{}];

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const kind: string = descriptor.type ?? "";
	const timestamp = kind == "timestamp";
	let slot: QuerySetSlot = {
		samples: NO_SAMPLE_BUFFER,
		visibility: NO_BUFFER,
	};
	if (timestamp) {
		slot.samples = mtlNewSampleBuffer(device, descriptor.count, labelText(descriptor.label));
		if (slot.samples == null) {
			const log: string = mtlErrorLog() as string;
			stop(
				`newCounterSampleBufferWithDescriptor failed for ` +
					`${labelOf(descriptor.label)}:\n${log}`,
			);
		}
	} else {
		const bytes = (descriptor.count as int64) * QUERY_BYTES;
		slot.visibility = mtlNewMappableBuffer(device, bytes, 0);
		if (slot.visibility == null) {
			stop(`newBufferWithLength failed for ${labelOf(descriptor.label)}`);
		}
		mtlSetLabel(slot.visibility as Ptr<void>, labelText(descriptor.label));
	}
	put(querySets, id, slot);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	const index = querySetRecords.slotIndex(querySet.id);
	if (querySetRecords.slots[index].timestamp) {
		mtlReleaseSampleBuffer(querySets[index].samples);
	} else {
		mtlReleaseBuffer(querySets[index].visibility);
	}
	vacate(querySets, querySet.id);
}

// A timestamp resolves in the counters' own ticks, which are nanoseconds on the devices
// features() reports timestamp-query for (an Intel GPU's tick is 83.333 ns and is refused).
export function resolveQuerySet(
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	const q = querySetRecords.slotIndex(querySet.id);
	const b = bufferRecords.slotIndex(destination.id);
	beginFrame();
	if (querySetRecords.slots[q].timestamp) {
		mtlResolveCounters(
			commandBuffer,
			querySets[q].samples,
			firstQuery,
			queryCount,
			useBuffer(b),
			destinationOffset,
		);
	} else {
		mtlBlitBufferToBuffer(
			commandBuffer,
			querySets[q].visibility,
			(firstQuery as int64) * QUERY_BYTES,
			useBuffer(b),
			destinationOffset,
			(queryCount as int64) * QUERY_BYTES,
		);
	}
}

export function beginOcclusionQuery(queryIndex: int32): void {
	mtlSetVisibility(encoder, 1, (queryIndex as int64) * QUERY_BYTES);
}

export function endOcclusionQuery(): void {
	mtlSetVisibility(encoder, 0, (occlusionQueryIndex() as int64) * QUERY_BYTES);
}
