import { GPUBuffer, GPUQuerySet, GPUQuerySetDescriptor } from "../types.ms";
import { bufferRecords, put, querySetRecords, slotIndex, vacate } from "../pool.ms";
import { buffers } from "./buffer";
import { storeTicks } from "./bytes.ms";

const TIMESTAMP_STEP: uint64 = 1000;

struct QuerySetSlot {
	values: Vec<uint64>;
}

let ticks: uint64 = 0;

export let querySets: Vec<QuerySetSlot> = [{}];

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const slot: QuerySetSlot = { values: new Array(descriptor.count) };
	put(querySets, id, slot);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	vacate(querySets, querySet.id);
}

export function resetTicks(): void { ticks = 0; }

export function writeTimestamp(querySet: uint32, queryIndex: int32): void {
	const q = querySetRecords.slotIndex(querySet);
	ticks += TIMESTAMP_STEP;
	querySets[q].values[queryIndex] = ticks;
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
	storeTicks(buffers[b].bytes, destinationOffset, querySets[q].values, firstQuery, queryCount);
}
