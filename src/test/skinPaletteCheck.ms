import { approx } from "./helpers";
import {
	Mat4,
	vec3,
	project,
	identity,
	translation,
	rotationZ,
	scaling,
	multiplyAffine,
} from "../math/math3d";
import {
	SkinPalette,
	SkinPaletteError,
	SKIN_PALETTE_FLOATS,
	SKIN_PALETTE_BYTES,
	create,
	checkPalette,
	paletteBlock,
	writePalette,
} from "../void3d/skinPalette";

function paletteScratch(length: int32 = SKIN_PALETTE_FLOATS): Vec<float32> {
	let result: Vec<float32> = [];
	for (let i = 0; i < length; i++) { result.push(99.0); }
	return result;
}

function posed(worlds: Readonly<Span<Mat4>>, inverses: Readonly<Span<Mat4>>): Vec<Mat4> {
	let result: Vec<Mat4> = [];
	for (let i = 0; i < worlds.length; i++) { result.push(inverses[i].multiplyAffine(worlds[i])); }
	return move result;
}

test "a skin palette has 64 affine joints, 768 floats and 3072 bytes, not a rig limit" {
	assert SKIN_PALETTE_FLOATS == 768;
	assert SKIN_PALETTE_BYTES == 3072;
	let slots: Vec<int32> = [];
	for (let i = 0; i < 64; i++) { slots.push(i); }
	const full = SkinPalette.create(slots);
	assert full.ok;
	slots.push(64);
	const tooLarge = SkinPalette.create(slots);
	assert !tooLarge.ok;
	if (!tooLarge.ok) { assert tooLarge.error == SkinPaletteError.PaletteTooLarge; }
	const empty = SkinPalette.create([]);
	assert !empty.ok;
}

test "palette owns its joint map rather than aliasing the constructor input" {
	let slots: Vec<int32> = [1, 0];
	const made = SkinPalette.create(slots);
	assert made.ok;
	if (!made.ok) { return; }
	slots[0] = 0;
	assert made.value.joints[0] == 1;
}

test "palette packs IBM before joint world in the joint-map order" {
	const made = SkinPalette.create([1, 0]);
	assert made.ok;
	if (!made.ok) { return; }
	const worlds: Vec<Mat4> = [
		translation(0.0, 0.0, 7.0),
		rotationZ(1.57079632679).multiplyAffine(translation(5.0, 0.0, 0.0)),
	];
	const inverses: Vec<Mat4> = [identity(), translation(-2.0, 0.0, 0.0)];
	let packed = paletteScratch();
	const joints = posed(worlds, inverses);
	assert made.value.checkPalette(inverses, joints).ok;
	made.value.writePalette(joints, packed);
	const point = vec3(2.0, 0.0, 0.0).project(inverses[1].multiplyAffine(worlds[1]));
	assert approx(packed[0] * 2.0 + packed[3], point.x);
	assert approx(packed[4] * 2.0 + packed[7], point.y);
	assert approx(packed[8] * 2.0 + packed[11], point.z);
	assert approx(point.x, 5.0) && approx(point.y, 0.0);
	assert approx(packed[12 + 11], 7.0);
}

test "a palette block is identity past the joints a write fills, and a write leaves those slots alone" {
	const made = SkinPalette.create([0]);
	assert made.ok;
	if (!made.ok) { return; }
	let packed = paletteBlock();
	const moved: Vec<Mat4> = [translation(1.0, 2.0, 3.0)];
	made.value.writePalette(moved, packed);
	assert approx(packed[11], 3.0);
	for (let joint = 1; joint < 64; joint++) {
		for (let field = 0; field < 12; field++) {
			const expected: float32 = field == 0 || field == 5 || field == 10 ? 1.0 : 0.0;
			assert approx(packed[joint * 12 + field], expected);
		}
	}
	packed[5 * 12 + 3] = 7.0;
	made.value.writePalette(moved, packed);
	assert packed[5 * 12 + 3] == 7.0;
}

test "a global joint index outside the pose refuses" {
	const made = SkinPalette.create([0, 2]);
	assert made.ok;
	if (!made.ok) { return; }
	const checked = made.value.checkPalette([identity()], [identity()]);
	assert !checked.ok && checked.error == SkinPaletteError.JointOutOfRange;
}

test "a palette refuses an inverse bind that is not affine and a pose of another length" {
	const made = SkinPalette.create([0]);
	assert made.ok;
	if (!made.ok) { return; }
	const projective = made.value.checkPalette([{ ...identity(), m14: 1.0 }], [identity()]);
	assert !projective.ok && projective.error == SkinPaletteError.NotAffine;
	const mismatch = made.value.checkPalette([], [identity()]);
	assert !mismatch.ok && mismatch.error == SkinPaletteError.PoseLength;
	const negative = SkinPalette.create([-1]);
	assert !negative.ok && negative.error == SkinPaletteError.JointOutOfRange;
}

test "a palette refuses an overflow and a non-finite entry of either factor, against zeros too" {
	const made = SkinPalette.create([0]);
	assert made.ok;
	if (!made.ok) { return; }
	const large: float32 = 1e20;
	const none: float32 = 0.0;
	const holes: Vec<float32> = [NaN as float32, 1.0 / none, -1.0 / none];
	let worlds: Vec<Mat4> = [scaling(large, large, large)];
	let inverses: Vec<Mat4> = [scaling(large, large, large)];
	for (const hole of holes) {
		for (const bad of [
			{ ...identity(), m11: hole }, { ...identity(), m23: hole }, { ...identity(), m31: hole },
			{ ...identity(), m42: hole },
		]) {
			worlds.push(bad); inverses.push(identity());
			worlds.push(identity()); inverses.push(bad);
			worlds.push(bad); inverses.push(scaling(0.0, 0.0, 0.0));
			worlds.push(scaling(0.0, 0.0, 0.0)); inverses.push(bad);
		}
	}
	const joints = posed(worlds, inverses);
	for (let i = 0; i < worlds.length; i++) {
		const refused = made.value.checkPalette(inverses[i..i + 1], joints[i..i + 1]);
		assert !refused.ok && refused.error == SkinPaletteError.NonFinite;
	}
	assert worlds.length == 49;
}

test "palette map may repeat a joint to fill the reference splitter's index holes" {
	const made = SkinPalette.create([0, 1, 0]);
	assert made.ok;
	if (!made.ok) { return; }
	let packed = paletteScratch();
	const shifted: Vec<Mat4> = [translation(2.0, 0.0, 0.0), translation(3.0, 0.0, 0.0)];
	assert made.value.checkPalette([identity(), identity()], shifted).ok;
	made.value.writePalette(shifted, packed);
	assert approx(packed[3], 2.0) && approx(packed[15], 3.0) && approx(packed[27], 2.0);
}
