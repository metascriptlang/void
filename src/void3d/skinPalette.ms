import { Mat4 } from "../math/math3d";

export const MAX_SKIN_PALETTE_JOINTS: int32 = 64;
export const SKIN_JOINT_FLOATS: int32 = 12;
export const SKIN_PALETTE_FLOATS: int32 = MAX_SKIN_PALETTE_JOINTS * SKIN_JOINT_FLOATS;
export const SKIN_PALETTE_BYTES: int32 = SKIN_PALETTE_FLOATS * 4;

export enum SkinPaletteError {
	Empty,
	PaletteTooLarge,
	JointOutOfRange,
	PoseLength,
	NotAffine,
	NonFinite,
}

export struct SkinPalette {
	joints: Vec<int32>;
}

export function create(
	this typeof SkinPalette,
	joints: Readonly<Span<int32>>,
): Result<SkinPalette, SkinPaletteError> {
	if (joints.length < 1) { return Result.err(SkinPaletteError.Empty); }
	if (joints.length > MAX_SKIN_PALETTE_JOINTS) {
		return Result.err(SkinPaletteError.PaletteTooLarge);
	}
	let palette: SkinPalette = { joints: [] };
	for (const joint of joints) {
		if (joint < 0) { return Result.err(SkinPaletteError.JointOutOfRange); }
		palette.joints.push(joint);
	}
	return Result.ok(move palette);
}

// A float64 holds the sum of sixteen finite float32s, so the sum is finite exactly when they all are.
@inline function isFinite(this m: Readonly<Mat4>): boolean {
	const row1: float64 = ((m.m11 as float64) + m.m12) + ((m.m13 as float64) + m.m14);
	const row2: float64 = ((m.m21 as float64) + m.m22) + ((m.m23 as float64) + m.m24);
	const row3: float64 = ((m.m31 as float64) + m.m32) + ((m.m33 as float64) + m.m34);
	const row4: float64 = ((m.m41 as float64) + m.m42) + ((m.m43 as float64) + m.m44);
	return Number.isFinite((row1 + row2) + (row3 + row4));
}

@inline function isAffine(this matrix: Readonly<Mat4>): boolean {
	return matrix.m14 == 0.0 && matrix.m24 == 0.0 &&
		matrix.m34 == 0.0 && matrix.m44 == 1.0;
}

@inline function writeAffineColumns(this matrix: Readonly<Mat4>, output: Span<float32>, at: int32): void {
	output[at] = matrix.m11; output[at + 1] = matrix.m21;
	output[at + 2] = matrix.m31; output[at + 3] = matrix.m41;
	output[at + 4] = matrix.m12; output[at + 5] = matrix.m22;
	output[at + 6] = matrix.m32; output[at + 7] = matrix.m42;
	output[at + 8] = matrix.m13; output[at + 9] = matrix.m23;
	output[at + 10] = matrix.m33; output[at + 11] = matrix.m43;
}

export function paletteBlock(): Vec<float32> {
	let block: Vec<float32> = [];
	for (let slot = 0; slot < MAX_SKIN_PALETTE_JOINTS; slot++) {
		for (let field = 0; field < SKIN_JOINT_FLOATS; field++) {
			block.push(field == 0 || field == 5 || field == 10 ? 1.0 : 0.0);
		}
	}
	return move block;
}

// `jointMatrices[joint]` is `inverseBindMatrices[joint]` times the joint's affine world, and is finite only
// when both are.
export function checkPalette(
	this palette: Readonly<SkinPalette>,
	inverseBindMatrices: Readonly<Span<Mat4>>,
	jointMatrices: Readonly<Span<Mat4>>,
): Result<void, SkinPaletteError> {
	if (palette.joints.length < 1) { return Result.err(SkinPaletteError.Empty); }
	if (palette.joints.length > MAX_SKIN_PALETTE_JOINTS) {
		return Result.err(SkinPaletteError.PaletteTooLarge);
	}
	if (jointMatrices.length != inverseBindMatrices.length) {
		return Result.err(SkinPaletteError.PoseLength);
	}
	for (const joint of palette.joints) {
		if (joint < 0 || joint >= jointMatrices.length) {
			return Result.err(SkinPaletteError.JointOutOfRange);
		}
		if (!inverseBindMatrices[joint].isAffine()) { return Result.err(SkinPaletteError.NotAffine); }
		if (!jointMatrices[joint].isFinite()) { return Result.err(SkinPaletteError.NonFinite); }
	}
	return Result.ok(null);
}

// The palette's own slots, in joint-map order, of a pose `checkPalette` accepted.
export function writePalette(
	this palette: Readonly<SkinPalette>,
	jointMatrices: Readonly<Span<Mat4>>,
	output: Span<float32>,
): void {
	for (let slot = 0; slot < palette.joints.length; slot++) {
		jointMatrices[palette.joints[slot]].writeAffineColumns(output, slot * SKIN_JOINT_FLOATS);
	}
}
