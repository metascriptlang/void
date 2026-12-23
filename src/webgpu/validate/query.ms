import { GPUPassTimestampWrites } from "../types/descriptors.ms";
import { refuse } from "../types/stop.ms";
import { bufferRecords, querySetRecords } from "../pool.ms";
import { slotIndex } from "../pool/handles.ms";
import { QueryState } from "../pool/records.ms";
import { encoder, occlusionReuseRefusal } from "./encoder.ms";
import {
	checkedOcclusionRange,
	checkedOcclusionSetKind,
	checkedResolveQuerySet,
	checkedTimestampWrites,
	queriesWrittenRefusal,
} from "./queryRules.ms";

export function checkedOcclusionReuse(queryIndex: int32, lastPass: int64): void {
	refuse(encoder.occlusionReuseRefusal(queryIndex, lastPass));
}

export function checkedResolveQueries(
	querySet: uint32,
	firstQuery: int32,
	queryCount: int32,
	destination: uint32,
	destinationOffset: int64,
): void {
	const q = querySetRecords.slotIndex(querySet);
	const b = bufferRecords.slotIndex(destination);
	checkedResolveQuerySet(
		querySetRecords.slots[q].count,
		firstQuery,
		queryCount,
		destination,
		bufferRecords.slots[b].usage,
		bufferRecords.slots[b].size,
		destinationOffset,
	);
	refuse(queriesWrittenRefusal(querySetRecords.slots[q], firstQuery, queryCount));
}

export function checkedPassQueries(
	member: string,
	writes: GPUPassTimestampWrites,
	occlusionSet: uint32,
): void {
	if (writes.querySet.id != 0) {
		const q = querySetRecords.slotIndex(writes.querySet.id);
		checkedTimestampWrites(
			member,
			writes,
			querySetRecords.slots[q].timestamp,
			querySetRecords.slots[q].count,
		);
	}
	if (occlusionSet != 0) {
		checkedOcclusionSetKind(
			querySetRecords.slots[querySetRecords.slotIndex(occlusionSet)].timestamp,
		);
	}
}

export function markTimestampsWritten(writes: GPUPassTimestampWrites): void {
	if (writes.querySet.id == 0) { return; }
	const q = querySetRecords.slotIndex(writes.querySet.id);
	if (writes.beginningOfPassWriteIndex >= 0) {
		querySetRecords.slots[q].state[writes.beginningOfPassWriteIndex] = QueryState.Written;
	}
	if (writes.endOfPassWriteIndex >= 0) {
		querySetRecords.slots[q].state[writes.endOfPassWriteIndex] = QueryState.Written;
	}
}

export function checkedOcclusionQuery(queryIndex: int32): void {
	const q = querySetRecords.slotIndex(encoder.occlusionSet);
	checkedOcclusionRange(queryIndex, querySetRecords.slots[q].count);
	checkedOcclusionReuse(queryIndex, querySetRecords.slots[q].usedPass[queryIndex]);
}

export function markOcclusionBegun(queryIndex: int32): void {
	const q = querySetRecords.slotIndex(encoder.occlusionSet);
	querySetRecords.slots[q].usedPass[queryIndex] = encoder.serial;
	querySetRecords.slots[q].state[queryIndex] = QueryState.Open;
}

export function markOcclusionEnded(): void {
	querySetRecords.slots[querySetRecords.slotIndex(
		encoder.occlusionSet,
	)].state[encoder.occlusionIndex] = QueryState.Written;
}
