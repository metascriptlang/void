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

function isFinite(this matrix: Mat4): boolean {
	return Number.isFinite(matrix.m11) && Number.isFinite(matrix.m12) &&
		Number.isFinite(matrix.m13) && Number.isFinite(matrix.m14) &&
		Number.isFinite(matrix.m21) && Number.isFinite(matrix.m22) &&
		Number.isFinite(matrix.m23) && Number.isFinite(matrix.m24) &&
		Number.isFinite(matrix.m31) && Number.isFinite(matrix.m32) &&
		Number.isFinite(matrix.m33) && Number.isFinite(matrix.m34) &&
		Number.isFinite(matrix.m41) && Number.isFinite(matrix.m42) &&
		Number.isFinite(matrix.m43) && Number.isFinite(matrix.m44);
}

function isAffine(this matrix: Mat4): boolean {
	return matrix.m14 == 0.0 && matrix.m24 == 0.0 &&
		matrix.m34 == 0.0 && matrix.m44 == 1.0;
}

function writeAffineColumns(this matrix: Mat4, output: Span<float32>): void {
	output[0] = matrix.m11; output[1] = matrix.m21;
	output[2] = matrix.m31; output[3] = matrix.m41;
	output[4] = matrix.m12; output[5] = matrix.m22;
	output[6] = matrix.m32; output[7] = matrix.m42;
	output[8] = matrix.m13; output[9] = matrix.m23;
	output[10] = matrix.m33; output[11] = matrix.m43;
}

// A block whose slots past a palette's joints stay identity for good: writePalette writes only the
// palette's own slots, as a skin's joint buffer holds only its joints.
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
	this palette: SkinPalette,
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
	this palette: SkinPalette,
	jointMatrices: Readonly<Span<Mat4>>,
	output: Span<float32>,
): void {
	for (let slot = 0; slot < palette.joints.length; slot++) {
		const start: int32 = slot * SKIN_JOINT_FLOATS;
		jointMatrices[palette.joints[slot]].writeAffineColumns(
			output[start..start + SKIN_JOINT_FLOATS],
		);
	}
}
