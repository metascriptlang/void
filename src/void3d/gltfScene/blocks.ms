import { RenderState } from "../../gpu/state";
import { GltfMaterial, GltfAlphaMode, GltfPbr, GltfTextureTransform } from "../gltf";
import {
	LINE_COLOR,
	LINE_LENGTH_SCALE,
	LINE_UNIFORM_LENGTH,
	LINE_WIDTH,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	MATERIAL_SOLID,
	ProgramKey,
	EMISSIVE_COLOR,
	EMISSIVE_STRENGTH,
	EMISSIVE_LENGTH,
	MOVING_LENGTH,
	MOVING_UV_MATRIX,
	MOVING_UV_OFFSET,
	MOVING_BACK_UV_MATRIX,
	PBR_VALUES,
	PBR_OCCLUSION_STRENGTH,
	PBR_MATERIAL_UNIFORM_LENGTH,
	PBR_UV_MATRIX,
	PBR_UV_OFFSET,
	emissiveBase,
	movingBase,
} from "../gpu3d";
import { pbrBlock } from "../material";
import { PbrProperties, gltfMap } from "../pbrResponse";
import { linearToSrgb } from "../../math/math3d";
import { sinf, cosf } from "../../math/mat4";
import { GltfSceneError } from "./error";

// `block` is the lit block every material starts from, a preset's floats included (RAMP_LEVELS);
// `pass` gives culling, depth test and colour mask, the material's kind its blend and depth write;
export interface GltfMaterialSetup {
	pass: RenderState;
	block: Vec<float32>;
	receiveShadows?: boolean;
}

// KHR_texture_transform as a UV transform's matrix and offset: translation, rotation, scale,
// with the rotation negated as Bevy's texture_transform_to_affine2 (bevy_gltf
// loader/gltf_ext/texture.rs:59-65) and three.js' Texture.rotation apply it.
function writeUvTransform(
	ref values: Vec<float32>,
	matrixAt: int32,
	offsetAt: int32,
	transform: GltfTextureTransform,
): void {
	const c: float32 = cosf(transform.rotation);
	const s: float32 = sinf(transform.rotation);
	values[matrixAt] = transform.scaleU * c;
	values[matrixAt + 1] = -transform.scaleU * s;
	values[matrixAt + 2] = transform.scaleV * s;
	values[matrixAt + 3] = transform.scaleV * c;
	values[offsetAt] = transform.offsetU;
	values[offsetAt + 1] = transform.offsetV;
}

export function pbrValuesOf(
	source: GltfMaterial,
	program: ProgramKey,
): Result<Vec<float32>, GltfSceneError> {
	// A GltfPhysical has its factors in its own block, and this one is only the key's.
	const pbr: GltfPbr | null =
		source.physical === null ? source.pbr : { metallic: 1.0, roughness: 1.0 };
	if (pbr === null) { return Result.err(GltfSceneError.PbrValueRefused); }
	const properties = PbrProperties.gltfMap(pbr.metallic, pbr.roughness);
	if (!properties.ok) { return Result.err(GltfSceneError.PbrValueRefused); }
	const block = pbrBlock(program, properties.value);
	if (!block.ok) { return Result.err(GltfSceneError.PbrValueRefused); }
	return Result.ok(block.value);
}

// The material's block: the setup's floats with the double-sided flag and alpha kill written
// over them, a pbr key's factors after them, and an emissive key's colour and strength after
// those at emissiveBase.
export function gltfBlockOf(
	setup: GltfMaterialSetup,
	source: GltfMaterial,
	program: ProgramKey,
): Vec<float32> {
	let values: Vec<float32> = [];
	if (source.lines) {
		values = new Array(LINE_UNIFORM_LENGTH);
		values[LINE_WIDTH] = 1.0;
		values[LINE_LENGTH_SCALE] = 1.0;
		for (let i = 0; i < 4; i++) { values[LINE_COLOR + i] = 1.0; }
		return values;
	}
	for (const value of setup.block) { values.push(value); }
	const sides: float32 = source.doubleSided ? 1.0 : 0.0;
	values[MATERIAL_DOUBLE_SIDED] =
		source.alphaMode == GltfAlphaMode.Blend ? sides : sides + MATERIAL_SOLID;
	values[MATERIAL_ALPHA_KILL] = source.alphaKill;
	if (program.pbr) {
		const held = pbrValuesOf(source, program);
		if (!held.ok) { unreachable; }
		for (let i = PBR_VALUES; i < PBR_MATERIAL_UNIFORM_LENGTH; i++) {
			values.push(held.value[i]);
		}
		const maps = source.pbrMaps;
		if (program.pbrMaps && maps !== null) {
			values[PBR_OCCLUSION_STRENGTH] = maps.occlusionStrength;
		}
		writeUvTransform(values, PBR_UV_MATRIX, PBR_UV_OFFSET, source.uvTransform);
	}
	if (program.uvTransform) {
		const at: int32 = movingBase(program);
		if ((values.length as int32) != at) { unreachable; }
		for (let i = 0; i < MOVING_LENGTH; i++) { values.push(0.0); }
		writeUvTransform(values, at + MOVING_UV_MATRIX, at + MOVING_UV_OFFSET, source.uvTransform);
		values[at + MOVING_BACK_UV_MATRIX] = 1.0;
		values[at + MOVING_BACK_UV_MATRIX + 3] = 1.0;
	}
	if (program.emissive) {
		if ((values.length as int32) != emissiveBase(program)) { unreachable; }
		for (let i = 0; i < EMISSIVE_LENGTH; i++) { values.push(0.0); }
		const at: int32 = emissiveBase(program) + EMISSIVE_COLOR;
		values[at] = linearToSrgb(source.emissive.x);
		values[at + 1] = linearToSrgb(source.emissive.y);
		values[at + 2] = linearToSrgb(source.emissive.z);
		values[emissiveBase(program) + EMISSIVE_STRENGTH] = source.emissiveStrength;
	}
	return values;
}
