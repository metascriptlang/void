import { GPUBufferUsage } from "../types/constants.ms";
import { GPUPassTimestampWrites, GPUQuerySetDescriptor } from "../types/descriptors.ms";
import { hasFlag } from "../types/flags.ms";
import { refuse, stop } from "../types/stop.ms";
import { QuerySetRecord, QueryState } from "../pool/records.ms";

// `count` is the query set's size; an occlusion set cannot take timestamp writes.
@noinline export function checkedTimestampWrites(
	member: string,
	writes: GPUPassTimestampWrites,
	timestamp: boolean,
	count: int32,
): void {
	if (!timestamp) { stop(`${member}.querySet is an occlusion set: a timestamp set is required`); }
	const begin = writes.beginningOfPassWriteIndex;
	const end = writes.endOfPassWriteIndex;
	if (begin == end) {
		stop(
			`${member} writes index ${begin} at both ends: give each end its own index, or -1 ` +
				"(GPU_NO_QUERY_INDEX) to skip one",
		);
	}
	if (begin < -1 || begin >= count || end < -1 || end >= count) {
		stop(`${member} indices ${begin} and ${end} are outside the query set of ${count}`);
	}
}

export struct TimestampScale {
	multiplier: uint32;
	rightShift: uint32;
}

export function timestampScaleOf(periodNs: float32): TimestampScale {
	const upperLog2 = Math.max(Math.ceil(Math.log2(periodNs as float64)), 0.0) as uint32;
	const rightShift: uint32 = 16 - Math.min(upperLog2, 16 as uint32);
	return {
		multiplier: (periodNs * (((1 as uint32) << rightShift) as float32)) as uint32,
		rightShift,
	};
}

// Each query resolves to 8 bytes; returns that byte length.
@noinline export function checkedResolveQuerySet(
	setCount: int32,
	firstQuery: int32,
	queryCount: int32,
	destinationId: uint32,
	destinationUsage: int32,
	destinationSize: int64,
	destinationOffset: int64,
): int64 {
	if (firstQuery < 0 || queryCount < 0 || firstQuery + queryCount > setCount) {
		stop(`resolveQuerySet ${firstQuery}+${queryCount} overruns the query set of ${setCount}`);
	}
	if (!hasFlag(destinationUsage, GPUBufferUsage.QUERY_RESOLVE as int32)) {
		stop(`resolveQuerySet: GPUBuffer ${destinationId} was created without QUERY_RESOLVE`);
	}
	if (destinationOffset < 0 || destinationOffset % 256 != 0) {
		stop(`resolveQuerySet destinationOffset ${destinationOffset} is not a multiple of 256`);
	}
	const bytes = (queryCount as int64) * 8;
	if (destinationOffset + bytes > destinationSize) {
		stop(
			`resolveQuerySet of ${bytes} bytes at ${destinationOffset} overruns GPUBuffer ` +
				`${destinationId} of ${destinationSize}`,
		);
	}
	return bytes;
}

export function occlusionRangeRefusal(queryIndex: int32, count: int32): string {
	if (queryIndex < 0 || queryIndex >= count) {
		return `beginOcclusionQuery index ${queryIndex} is outside the query set of ${count}`;
	}
	return "";
}

export function occlusionSetKindRefusal(isTimestampSet: boolean): string {
	return isTimestampSet
		? "GPURenderPassDescriptor.occlusionQuerySet is a timestamp set: an occlusion set is " +
			"required"
		: "";
}

export function checkedOcclusionRange(queryIndex: int32, count: int32): void {
	refuse(occlusionRangeRefusal(queryIndex, count));
}

export function checkedOcclusionSetKind(isTimestampSet: boolean): void {
	refuse(occlusionSetKindRefusal(isTimestampSet));
}

export function querySetRefusal(descriptor: GPUQuerySetDescriptor, timestamps: boolean): string {
	const kind: string = descriptor.type ?? "";
	if (kind != "timestamp" && kind != "occlusion") {
		return `GPUQuerySetDescriptor.type '${kind}' is neither 'timestamp' nor 'occlusion'`;
	}
	if (descriptor.count < 1 || descriptor.count > 4096) {
		return `GPUQuerySetDescriptor.count ${descriptor.count} is outside 1..4096`;
	}
	if (kind == "timestamp" && !timestamps) {
		return "this device has no timestamp queries: features().has('timestamp-query') is false";
	}
	return "";
}

export function queriesWrittenRefusal(
	set: QuerySetRecord,
	firstQuery: int32,
	queryCount: int32,
): string {
	for (let i = firstQuery; i < firstQuery + queryCount; i++) {
		if (set.state[i] == QueryState.Unwritten) {
			return `resolveQuerySet: query ${i} was never written`;
		}
		if (set.state[i] == QueryState.Open) { return `resolveQuerySet: query ${i} is still open`; }
	}
	return "";
}

export function checkedQuerySet(descriptor: GPUQuerySetDescriptor, timestamps: boolean): void {
	refuse(querySetRefusal(descriptor, timestamps));
}
