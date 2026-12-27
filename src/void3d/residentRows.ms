// Bevy's retained MeshInputUniform buffer (84e2d2c bevy_render/src/batching/gpu_preprocessing.rs,
// written only for changed entities): the cull rows' 64-byte world rows kept in one storage
// buffer, indexed by item slot, and each frame only the slots written since the last upload go
// up, at their offsets. A frame then hands the GPU one index per visible item
// (passList.ms cutBinnedIndices) instead of its row.

import { DOOR_BUFFER_STORAGE, doorMakeBuffer, doorUpdateBufferRangeOf } from "../gpu/doorGpu.ms";
import { contextGeneration } from "../gpu/door";
import { destroyBuffer } from "../gpu/draw";
import { stop } from "./stop";
import { MESH_INSTANCE_STRIDE } from "./draw";
import { ItemCulls } from "./itemCull";
import { BufferId, NO_BUFFER } from "../gpu/handles";

const ROW_BYTES: int64 = (MESH_INSTANCE_STRIDE as int64) * 4;
// Past this share of changed slots a frame uploads the whole table instead of the changed ranges.
const SPARSE_UPLOAD_SHARE: float64 = 0.15;
const MIN_ROWS: int32 = 1024;

// `ranges` is scratch: a first slot and a slot count per upload.
export interface ResidentRows {
	buffer: BufferId;
	capacity: int32;
	generation: int32;
	ranges: Vec<int32>;
	slots: Vec<uint32>;
}

export function empty(this typeof ResidentRows): ResidentRows {
	return { buffer: NO_BUFFER, capacity: 0, generation: 0, ranges: [], slots: [] };
}

export function releaseResidentRows(resident: ResidentRows): void {
	if (resident.buffer != NO_BUFFER && resident.generation == contextGeneration()) {
		destroyBuffer(resident.buffer);
	}
	resident.buffer = NO_BUFFER;
	resident.capacity = 0;
}

// The runs of consecutive slots `culls` changed below `count`, as first and count pairs into
// `ranges`; false when they are past SPARSE_UPLOAD_SHARE of the rows and the whole table goes up
// instead. Either way the changed set starts empty again.
export function takeRowRanges(culls: ItemCulls, count: int32, ref ranges: Vec<int32>): boolean {
	ranges.shrink(0);
	const sparse: boolean = (culls.changed.length as float64) <=
		(count as float64) * SPARSE_UPLOAD_SHARE;
	for (const slot of culls.changed) {
		culls.marked[slot] = false;
		if (!sparse || slot >= count) { continue; }
		const last: int32 = (ranges.length as int32) - 2;
		if (last >= 0 && ranges[last] + ranges[last + 1] == slot) {
			ranges[last + 1] = ranges[last + 1] + 1;
		} else {
			ranges.push(slot);
			ranges.push(1);
		}
	}
	culls.changed.shrink(0);
	return sparse;
}

function writeRows(resident: ResidentRows, culls: ItemCulls, first: int32, count: int32): int64 {
	const from: int32 = first * MESH_INSTANCE_STRIDE;
	const to: int32 = (first + count) * MESH_INSTANCE_STRIDE;
	if (doorUpdateBufferRangeOf(resident.buffer, (first as int64) * ROW_BYTES,
		culls.worldRows[from..to]) != 1) {
		stop(`the kept rows' buffer refused rows ${first} to ${first + count}`);
	}
	return (count as int64) * ROW_BYTES;
}

// Brings the buffer up to `culls`' rows and answers the bytes written: the changed slots' rows,
// or every row when the buffer was made again (more rows than it holds, a lost context) or too
// many changed.
export function uploadResidentRows(resident: ResidentRows, culls: ItemCulls): int64 {
	const count: int32 = culls.rows.length as int32;
	const sparse: boolean = takeRowRanges(culls, count, resident.ranges);
	if (count == 0) { return 0; }
	const generation: int32 = contextGeneration();
	if (resident.buffer == NO_BUFFER || resident.generation != generation ||
		resident.capacity < count) {
		if (resident.buffer != NO_BUFFER && resident.generation == generation) {
			destroyBuffer(resident.buffer);
		}
		let capacity: int32 = Math.max(resident.capacity * 2, MIN_ROWS);
		while (capacity < count) { capacity = capacity * 2; }
		resident.buffer = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (capacity as int64) * ROW_BYTES);
		if (resident.buffer == NO_BUFFER) {
			stop(`could not make a kept-rows buffer of ${capacity} rows`);
		}
		resident.capacity = capacity;
		resident.generation = generation;
		return writeRows(resident, culls, 0, count);
	}
	if (!sparse) { return writeRows(resident, culls, 0, count); }
	let written: int64 = 0;
	for (let r = 0; r < (resident.ranges.length as int32); r = r + 2) {
		written = written + writeRows(resident, culls, resident.ranges[r], resident.ranges[r + 1]);
	}
	return written;
}
