import * as resources from "../resources";
import { vulkanCmdTimestamp, vulkanQueryPoolCreate, vulkanTimestampPeriod } from "../vulkan.h";
import { QUERY_TIMESTAMP } from "../constants";
import { commanded } from "../status";
import {
	GPUBuffer,
	GPUPassTimestampWrites,
	GPUQuerySet,
	GPUQuerySetDescriptor,
	stop,
} from "../../types.ms";
import { put, slotOf, vacate } from "../../pool.ms";
import { natives, ran } from "./device";

let queryPools: Vec<uint64> = [0];
let passEnd: GPUPassTimestampWrites = { querySet: { id: 0 }, beginningOfPassWriteIndex: -1, endOfPassWriteIndex: -1 };

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const kind: string = descriptor.type ?? "";
	if (kind != "timestamp") { refuseOcclusion(); }
	let pool: uint64 = 0;
	commanded(vulkanQueryPoolCreate(QUERY_TIMESTAMP, descriptor.count as uint32, pool));
	put(queryPools, id, pool);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	resources.retire(natives, resources.RetiredKind.QueryPool, queryPools[slotOf(querySet.id)], resources.NO_ALLOCATION);
	vacate(queryPools, querySet.id);
}

export function retireQuerySets(): void {
	for (const pool of queryPools) {
		if (pool != 0) { resources.retire(natives, resources.RetiredKind.QueryPool, pool, resources.NO_ALLOCATION); }
	}
	queryPools = [0];
}

export function resolveQuerySet(querySet: GPUQuerySet, firstQuery: int32, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	ran("resolveQuerySet", resources.copyQueryResults(natives, queryPools[slotOf(querySet.id)], firstQuery, queryCount, destination, destinationOffset));
}

export function timestampPeriod(): float32 {
	return vulkanTimestampPeriod();
}

export function beginTimestamps(writes: GPUPassTimestampWrites): void {
	if (writes.querySet.id != 0 && writes.beginningOfPassWriteIndex >= 0) {
		commanded(vulkanCmdTimestamp(queryPools[slotOf(writes.querySet.id)], writes.beginningOfPassWriteIndex as uint32, 0));
	}
	passEnd = writes;
}

export function endTimestamps(): void {
	if (passEnd.querySet.id != 0 && passEnd.endOfPassWriteIndex >= 0) {
		commanded(vulkanCmdTimestamp(queryPools[slotOf(passEnd.querySet.id)], passEnd.endOfPassWriteIndex as uint32, 1));
	}
	passEnd.querySet = { id: 0 };
}

@noinline function refuseOcclusion(): never {
	stop("vulkan: occlusion queries are not built on Vulkan yet; only timestamp query sets are");
}

export function beginOcclusionQuery(queryIndex: int32): void {
	refuseOcclusion();
}

export function endOcclusionQuery(): void {
	refuseOcclusion();
}
