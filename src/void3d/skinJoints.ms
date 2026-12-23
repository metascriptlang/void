// One joint buffer for every skin, as the reference keeps it: each skin takes a stable run of
// joint matrices in one staging array when it is bound and gives it back when its last node goes,
// a sync writes into the run, and the frame uploads what changed once. An instance names its run
// by the first joint.

import { Mat4 } from "../math/math3d";
import { SkinPalette, SKIN_JOINT_FLOATS, paletteBlock, writePalette } from "./skinPalette";
import {
	StoredRows, giveRun, markWritten, releaseBuffer, storedRows, takeRun, upload,
} from "./storedRows";

// A joint's offset rides in a float32 instance row, which holds integers exactly up to 2^24.
export const MAX_STORED_JOINTS: int32 = 1 << 24;
const MIN_JOINTS: int32 = 4096;

export interface SkinJoints {
	rows: StoredRows<float32>;
	// The uniform block of the skin being drawn, where the vertex stage reads no storage buffer.
	block: Vec<float32>;
}

export function empty(this typeof SkinJoints): SkinJoints {
	return {
		rows: storedRows(
			"skin joints", SKIN_JOINT_FLOATS, MIN_JOINTS, MAX_STORED_JOINTS, 0.0 as float32),
		block: paletteBlock(),
	};
}

export function releaseSkinJoints(joints: SkinJoints): void { joints.rows.releaseBuffer(); }

// The first joint of a new run of `count` joints.
export function allocateJoints(joints: SkinJoints, count: int32): int32 {
	return joints.rows.takeRun(count);
}

export function freeJoints(joints: SkinJoints, first: int32, count: int32): void {
	joints.rows.giveRun(first, count);
}

// The palette's joints of a pose, written to the run at `base`.
export function writeJoints(
	joints: SkinJoints,
	base: int32,
	palette: Readonly<SkinPalette>,
	jointMatrices: Readonly<Span<Mat4>>,
): void {
	const count: int32 = palette.joints.length as int32;
	joints.rows.markWritten(base, count);
	palette.writePalette(
		jointMatrices,
		joints.rows.values[base * SKIN_JOINT_FLOATS..(base + count) * SKIN_JOINT_FLOATS],
	);
}

// Brings the buffer up to the staged joints and answers the bytes written.
export function uploadSkinJoints(joints: SkinJoints): int64 { return joints.rows.upload(); }
