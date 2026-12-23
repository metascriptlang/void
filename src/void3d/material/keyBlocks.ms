import {
	ProgramKey,
	MOVING_UV_MATRIX,
	MOVING_BACK_UV_MATRIX,
	MATERIAL_COLOR,
	movingBase,
	uniformBlockLength,
	MATERIAL_UNIFORM_SLOT,
	PBR_METALNESS,
	PBR_ROUGHNESS,
	PBR_OCCLUSION,
	PBR_MATERIAL_UNIFORM_LENGTH,
	PBR_UV_MATRIX,
	PBR_SPECULAR,
	PBR_REFLECTANCE,
	COLOR_TRANSFORM_ADD,
	COLOR_TRANSFORM_LENGTH,
	COLOR_TRANSFORM_MATRIX,
	colorTransformBase,
	LOD_BIAS_LENGTH,
	LOD_BIAS_VALUE,
	lodBiasBase,
	FORWARD_SPECULAR_COLOR,
	FORWARD_SPECULAR_LENGTH,
	FORWARD_SPECULAR_POWER,
	forwardSpecularBase,
} from "../gpu3d";
import { Mat4, Vec3 } from "../../math/math3d";
import { PbrProperties, PbrResponseError, PBR_DEFAULT_REFLECTANCE } from "../pbrResponse";

// The block of a moving key (gpu3d.ms MOVING_*) with both UV transforms the identity, no scroll,
// no dissolve, the material colour white, and every other float 0; the caller sets its own
// values over it.
export function movingDefaults(key: ProgramKey): Vec<float32> {
	if (!key.moves()) {
		console.log(`void3d: movingDefaults for ${key.describe()}, which does not move`);
		unreachable;
	}
	let values: Vec<float32> = new Array(uniformBlockLength(key, MATERIAL_UNIFORM_SLOT));
	const base: int32 = movingBase(key);
	for (let i = 0; i < 4; i++) { values[MATERIAL_COLOR + i] = 1.0; }
	for (const matrix of [base + MOVING_UV_MATRIX, base + MOVING_BACK_UV_MATRIX]) {
		values[matrix] = 1.0;
		values[matrix + 3] = 1.0;
	}
	return values;
}

// The block of a pbr key (gpu3d.ms PBR_*) holding `properties`, the material colour white, the
// identity UV transform and Bevy's default specular (white, reflectance 0.5), every other float 0
// for the caller to set. Roughness 0 is refused:
// Heaps' BRDF has no guard at that endpoint (BRDF.hx:48-53), and pbrResponse.ms reports it as
// ZeroRoughness rather than invent a floor.
export function pbrBlock(
	key: ProgramKey,
	properties: PbrProperties,
): Result<Vec<float32>, PbrResponseError> {
	if (!key.pbr) {
		console.log(`void3d: pbrBlock for ${key.describe()}, which is not pbr`);
		unreachable;
	}
	const checked: PbrProperties = try PbrProperties.heapsValues(
		properties.metalness, properties.roughness, properties.occlusion,
	);
	if (checked.roughness == 0.0) { return Result.err(PbrResponseError.ZeroRoughness); }
	let values: Vec<float32> = new Array(PBR_MATERIAL_UNIFORM_LENGTH);
	values[PBR_METALNESS] = checked.metalness;
	values[PBR_ROUGHNESS] = checked.roughness;
	values[PBR_OCCLUSION] = checked.occlusion;
	for (let i = 0; i < 4; i++) { values[MATERIAL_COLOR + i] = 1.0; }
	values[PBR_UV_MATRIX] = 1.0;
	values[PBR_UV_MATRIX + 3] = 1.0;
	for (let i = 0; i < 3; i++) { values[PBR_SPECULAR + i] = 1.0; }
	values[PBR_REFLECTANCE] = PBR_DEFAULT_REFLECTANCE;
	return Result.ok(values);
}

// `values`, a colour-transform key's own block, with the transform appended after it
// (gpu3d.ms COLOR_TRANSFORM_*): `matrix` on the surface colour, then `add` on its rgb.
export function appendColorTransform(
	ref values: Vec<float32>,
	key: ProgramKey,
	matrix: Mat4,
	add: Vec3,
): void {
	const base: int32 = colorTransformBase(key);
	if (!key.colorTransform || (values.length as int32) != base) {
		console.log(`void3d: appendColorTransform for ${key.describe()} over ` +
			`${values.length} floats, not its block of ${base}`);
		unreachable;
	}
	for (let i = 0; i < COLOR_TRANSFORM_LENGTH; i++) { values.push(0.0); }
	matrix.writeTo(values, base + COLOR_TRANSFORM_MATRIX);
	values[base + COLOR_TRANSFORM_ADD] = add.x;
	values[base + COLOR_TRANSFORM_ADD + 1] = add.y;
	values[base + COLOR_TRANSFORM_ADD + 2] = add.z;
}

// `values`, a mip-bias key's plain block, with the bias appended after it (gpu3d.ms LOD_BIAS_*):
// `levels` added to the mip level every sample of the base and normal textures picks, so 0 changes
// nothing and +2 reads two levels coarser.
export function appendLodBias(ref values: Vec<float32>, key: ProgramKey, levels: float32): void {
	const base: int32 = lodBiasBase(key);
	if (!key.lodBias || (values.length as int32) != base) {
		console.log(`void3d: appendLodBias for ${key.describe()} over ` +
			`${values.length} floats, not its block of ${base}`);
		unreachable;
	}
	for (let i = 0; i < LOD_BIAS_LENGTH; i++) { values.push(0.0); }
	values[base + LOD_BIAS_VALUE] = levels;
}

// `values`, a forward-specular key's plain block, with Heaps' specular appended after it
// (gpu3d.ms FORWARD_SPECULAR_*): BaseMesh's specColor, `color` times `amount`, and `power`.
// Heaps' defaults are white, 1 and 50 (BaseMesh.hx:117-119).
export function appendForwardSpecular(
	ref values: Vec<float32>,
	key: ProgramKey,
	color: Vec3,
	amount: float32,
	power: float32,
): void {
	const base: int32 = forwardSpecularBase(key);
	if (!key.forwardSpecular || (values.length as int32) != base) {
		console.log(`void3d: appendForwardSpecular for ${key.describe()} over ` +
			`${values.length} floats, not its block of ${base}`);
		unreachable;
	}
	for (let i = 0; i < FORWARD_SPECULAR_LENGTH; i++) { values.push(0.0); }
	values[base + FORWARD_SPECULAR_COLOR] = color.x * amount;
	values[base + FORWARD_SPECULAR_COLOR + 1] = color.y * amount;
	values[base + FORWARD_SPECULAR_COLOR + 2] = color.z * amount;
	values[base + FORWARD_SPECULAR_POWER] = power;
}
