import {
	dx12QueryBegin,
	dx12QueryEnd,
	dx12QueryHeapCreate,
	dx12TimestampFrequency,
} from "../d3d12.h";
import { put, slotOf, vacate } from "../../pool.ms";
import { GPUBuffer, GPUQuerySet, GPUQuerySetDescriptor } from "../../types.ms";
import { occlusionQueryIndex, occlusionSetId } from "../../validate.ms";
import { NativeError, checked, retire } from "../frame.ms";
import * as resources from "../resources.ms";
import {
	commanded,
	device,
	natives,
	opened,
	queue,
	ran,
	ring,
	setLabel,
	stopOnFrame,
} from "./device.ms";

const NANOSECONDS: uint64 = 1000000000;

enum QueryHeap {
	Occlusion = 0,
	Timestamp = 1,
}

enum QueryType {
	Occlusion = 0,
	Timestamp = 2,
}

struct QuerySetNative {
	heap: uint64;
	timestamp: boolean;
}

const NO_QUERY_SET: QuerySetNative = { heap: 0, timestamp: false };

let querySets: Vec<QuerySetNative> = [NO_QUERY_SET];

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	opened("createQuerySet");
	const kind: string = descriptor.type ?? "";
	const made = makeQuerySet(kind == "timestamp", descriptor.count);
	if (!made.ok) { stopOnFrame("createQuerySet", made.error); }
	put(querySets, id, made.value);
	setLabel(made.value.heap, descriptor.label);
}

function makeQuerySet(timestamp: boolean, count: int32): Result<QuerySetNative, NativeError> {
	let heap: uint64 = 0;
	try checked(dx12QueryHeapCreate(
		device,
		(timestamp ? QueryHeap.Timestamp : QueryHeap.Occlusion) as int32,
		count as uint32,
		heap,
	));
	return Result.ok({ heap: heap, timestamp: timestamp });
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	const set = querySets[slotOf(querySet.id)];
	retire(ring, set.heap);
	vacate(querySets, querySet.id);
}

export function writeTimestamp(querySet: uint32, queryIndex: int32): void {
	commanded(dx12QueryEnd(
		ring.list,
		querySets[slotOf(querySet)].heap,
		QueryType.Timestamp as int32,
		queryIndex as uint32,
	));
}

export function resolveQuerySet(
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	const set = querySets[slotOf(querySet.id)];
	const kind = set.timestamp ? QueryType.Timestamp : QueryType.Occlusion;
	ran(
		"resolveQuerySet",
		resources.resolveQueries(
			natives,
			ring,
			set.heap,
			kind as int32,
			firstQuery,
			queryCount,
			destination,
			destinationOffset,
		),
	);
}

export function timestampPeriod(): float32 {
	let frequency: uint64 = 0;
	commanded(dx12TimestampFrequency(queue, frequency));
	return ((NANOSECONDS as float64) / (frequency as float64)) as float32;
}

export function beginOcclusionQuery(queryIndex: int32): void {
	commanded(dx12QueryBegin(
		ring.list,
		querySets[slotOf(occlusionSetId())].heap,
		QueryType.Occlusion as int32,
		queryIndex as uint32,
	));
}

export function endOcclusionQuery(): void {
	commanded(dx12QueryEnd(
		ring.list,
		querySets[slotOf(occlusionSetId())].heap,
		QueryType.Occlusion as int32,
		occlusionQueryIndex() as uint32,
	));
}

export function dropQuerySets(): void { querySets = [NO_QUERY_SET]; }
