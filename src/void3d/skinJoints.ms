// One joint buffer for every skin, as the reference keeps it: each skin takes a stable run of
// joint matrices in one staging array when it is bound and gives it back when its last node goes,
// a sync writes into the run, and the frame uploads the array once. An instance names its run by
// the first joint. Freed runs are first-fit reused and merged with their neighbours, where the
// reference's allocator bins free runs by size for constant-time search.

import { DOOR_BUFFER_STORAGE, doorMakeBuffer, doorUpdateBufferRangeOf } from "../gpu/doorGpu.ms";
import { contextGeneration } from "../gpu/door";
import { destroyBuffer } from "../gpu/draw";
import { Mat4 } from "../math/math3d";
import { SkinPalette, SKIN_JOINT_FLOATS, paletteBlock, writePalette } from "./skinPalette";

// A joint's offset rides in a float32 instance row, which holds integers exactly up to 2^24.
export const MAX_STORED_JOINTS: int32 = 1 << 24;
const MIN_JOINTS: int32 = 4096;
const JOINT_BYTES: int64 = (SKIN_JOINT_FLOATS as int64) * 4;

export interface JointRun {
	first: int32;
	count: int32;
}

export interface SkinJoints {
	floats: Vec<float32>;
	count: int32;
	free: Vec<JointRun>;
	buffer: uint32;
	capacity: int32;
	generation: int32;
	dirty: boolean;
	// The uniform block of the skin being drawn, where the vertex stage reads no storage buffer.
	block: Vec<float32>;
}

export function empty(this typeof SkinJoints): SkinJoints {
	return {
		floats: [], count: 0, free: [], buffer: 0, capacity: 0, generation: 0, dirty: false,
		block: paletteBlock(),
	};
}

export function releaseSkinJoints(joints: SkinJoints): void {
	if (joints.buffer != 0 && joints.generation == contextGeneration()) {
		destroyBuffer(joints.buffer);
	}
	joints.buffer = 0;
	joints.capacity = 0;
}

// The first joint of a new run of `count` joints.
export function allocateJoints(joints: SkinJoints, count: int32): int32 {
	if (count < 1) {
		console.log(`void3d: a run of ${count} joints asked of the joint buffer`);
		unreachable;
	}
	for (let at = 0; at < joints.free.length; at++) {
		const run: JointRun = joints.free[at];
		if (run.count < count) { continue; }
		if (run.count == count) {
			joints.free.splice(at, 1);
		} else {
			joints.free[at] = { first: run.first + count, count: run.count - count };
		}
		return run.first;
	}
	if (joints.count > MAX_STORED_JOINTS - count) {
		console.log(`void3d: ${count} more joints past the ${joints.count} stored exceed ` +
			`MAX_STORED_JOINTS ${MAX_STORED_JOINTS}; free joints for reuse before binding more skins`);
		unreachable;
	}
	const base: int32 = joints.count;
	joints.count = base + count;
	while ((joints.floats.length as int32) < joints.count * SKIN_JOINT_FLOATS) { joints.floats.push(0.0); }
	return base;
}

// Gives the run back; a run at the end of the stored joints lowers `count` instead of waiting.
export function freeJoints(joints: SkinJoints, first: int32, count: int32): void {
	if (first < 0 || count < 1 || first + count > joints.count) {
		console.log(`void3d: free of ${count} joints at ${first} of ${joints.count} stored`);
		unreachable;
	}
	let at: int32 = 0;
	while (at < joints.free.length && joints.free[at].first < first) { at++; }
	const before: int32 = at - 1;
	if ((at < joints.free.length && joints.free[at].first < first + count) ||
		(before >= 0 && joints.free[before].first + joints.free[before].count > first)) {
		console.log(`void3d: free of ${count} joints at ${first} overlaps a free run; ` +
			"the run was freed twice");
		unreachable;
	}
	let run: JointRun = { first: first, count: count };
	if (at < joints.free.length && joints.free[at].first == first + count) {
		run.count += joints.free[at].count;
		joints.free.splice(at, 1);
	}
	if (before >= 0 && joints.free[before].first + joints.free[before].count == first) {
		run = { first: joints.free[before].first, count: joints.free[before].count + run.count };
		joints.free.splice(before, 1);
		at = before;
	}
	if (run.first + run.count == joints.count) {
		joints.count = run.first;
	} else {
		joints.free.splice(at, 0, run);
	}
}

// The palette's joints of a pose, written to the run at `base`.
export function writeJoints(
	joints: SkinJoints,
	base: int32,
	palette: Readonly<SkinPalette>,
	jointMatrices: Readonly<Span<Mat4>>,
): void {
	const count: int32 = palette.joints.length as int32;
	if (base < 0 || count < 1 || base + count > joints.count) {
		console.log(`void3d: ${count} joints written at ${base} of ${joints.count} stored`);
		unreachable;
	}
	palette.writePalette(
		jointMatrices, joints.floats[base * SKIN_JOINT_FLOATS..(base + count) * SKIN_JOINT_FLOATS],
	);
	joints.dirty = true;
}

// Brings the buffer up to the staged joints and answers the bytes written: all of them when a
// sync wrote since the last upload, the buffer was made again (more joints than it holds, a lost
// context), or none.
export function uploadSkinJoints(joints: SkinJoints): int64 {
	if (joints.count == 0) { return 0; }
	const generation: int32 = contextGeneration();
	const remade: boolean = joints.buffer == 0 || joints.generation != generation ||
		joints.capacity < joints.count;
	if (!remade && !joints.dirty) { return 0; }
	if (remade) {
		if (joints.buffer != 0 && joints.generation == generation) { destroyBuffer(joints.buffer); }
		let capacity: int32 = Math.max(joints.capacity * 2, MIN_JOINTS);
		while (capacity < joints.count) { capacity = capacity * 2; }
		joints.buffer = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (capacity as int64) * JOINT_BYTES);
		if (joints.buffer == 0) {
			console.log(`void3d: could not make a joint buffer of ${capacity} joints`);
			unreachable;
		}
		joints.capacity = capacity;
		joints.generation = generation;
	}
	if (doorUpdateBufferRangeOf(joints.buffer, 0,
		joints.floats[0..joints.count * SKIN_JOINT_FLOATS]) != 1) {
		console.log(`void3d: the joint buffer refused ${joints.count} joints`);
		unreachable;
	}
	joints.dirty = false;
	return (joints.count as int64) * JOINT_BYTES;
}
