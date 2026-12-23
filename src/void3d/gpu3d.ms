import {
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_PARALLAX,
	MATERIAL_SATURATION,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	MATERIAL_SOLID,
	MATERIAL_COLOR,
	UNLIT_MATERIAL_UNIFORM_LENGTH,
	UNLIT_MATERIAL_COLOR,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	BILLBOARD_COLOR,
	BILLBOARD_LIGHT,
	SOFT_PARTICLE_NEAR,
	SOFT_PARTICLE_INVERSE_LENGTH,
} from "./materialBlock";
export {
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_PARALLAX,
	MATERIAL_SATURATION,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	MATERIAL_SOLID,
	MATERIAL_COLOR,
	UNLIT_MATERIAL_UNIFORM_LENGTH,
	UNLIT_MATERIAL_COLOR,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	BILLBOARD_COLOR,
	BILLBOARD_LIGHT,
	SOFT_PARTICLE_NEAR,
	SOFT_PARTICLE_INVERSE_LENGTH,
} from "./materialBlock";
import { Program } from "./program";
export { Program } from "./program";
import {
	uniformBlockBytes as doorUniformBlockBytes,
	textureSlotMask as doorTextureSlotMask,
	samplerSlotMask as doorSamplerSlotMask,
	layoutFloats as doorLayoutFloats,
	layoutPerInstance as doorLayoutPerInstance,
	programLayout as doorProgramLayout,
} from "../gpu/door";
import {
	PipelineCache,
	IndexType,
	pipelineFor as pipelineForIds,
} from "../gpu/pipeline";
import { RenderState } from "../gpu/state";
import { TargetLayout } from "../gpu/target";
import { gpu3dShaderModule } from "./programModules.ms";
when (webgpu || webgl2) {
	import { gpu3dShaderModuleReflection } from "./programModules.ms";
}
import { programModuleFor } from "./programIr.ms";
import { ShaderTarget } from "../shader/layout";
import { buildTarget } from "../shader/buildTarget";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { GPU3D_PROGRAM_TABLE_LENGTH, PROGRAM_KEYS, PROGRAM_LAYOUTS } from "./programTableData.ms";
import { LAYOUT_COUNT, gpu3dVertexLayout } from "./vertexLayouts.ms";

import {
	DoorLayout,
	doorDestroyImage,
	doorImageAlive,
	doorMakeImage,
	doorMakeTexture,
	doorRegisterLayouts,
	doorRegisterPrograms,
	doorRegisterReflectedPrograms,
	doorTextureHeight,
	doorTextureWidth,
	doorUpdateTextureOf,
} from "../gpu/doorGpu.ms";
import { PixelFormat } from "../gpu/door";
import { Feature, hasDevice, hasFeature } from "../gpu/feature";

function registerLayouts(): int32 {
	let entries: Vec<DoorLayout> = [];
	for (let i = 0; i < LAYOUT_COUNT; i++) { entries.push({ buffers: gpu3dVertexLayout(i) }); }
	return doorRegisterLayouts(entries);
}

let layoutBase: int32 = registerLayouts();

function registerPrograms(): int32 {
	let layouts: Vec<int32> = [];
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) {
		layouts.push(layoutBase + PROGRAM_LAYOUTS[i]);
	}
	when (webgpu || webgl2) {
		return doorRegisterReflectedPrograms(gpu3dShaderModule, gpu3dShaderModuleReflection, layouts);
	} else {
		return doorRegisterPrograms(gpu3dShaderModule, layouts);
	}
}

let programBase: int32 = registerPrograms();

export enum Preset {
	Core,
	PixelArt,
	Shadow,
}

// hxsl's constant bits (Shader.hx updateConstantsFinal) and Bevy's MeshPipelineKey: one program
// per value. programKeys.txt declares the values the build ships; regen-shaders.sh compiles them.
export struct ProgramKey {
	program: Program;
	preset: Preset;
	// Texels are premultiplied: unpremultiplied before the decode, the output premultiplied (M27).
	premultiplied: boolean;
	// Discards a pixel whose alpha is below MATERIAL_ALPHA_KILL (M33).
	cutout: boolean;
	shadowed: boolean;
	// The sun's map binds as a depth texture with a comparison sampler and is read by
	// cascadePcf5At (shader3d.ms), the key of a frame whose sun samples with Pcf5.
	shadowPcf5: boolean;
	// The program without the spot map, cube map and cookie reads of a light record, which a frame
	// whose lights name none draws with: Heaps' PointShadow `enable` constant and Godot's
	// DISABLE_LIGHT_* (rasterizer_scene_gles3.cpp:3625). No row declares it; frameProgram links it.
	noRecordMaps: boolean;
	// The program of a frame whose positioned lights are all points, without the spot, capsule and
	// rectangle light code. Linked as noRecordMaps is.
	pointLightsOnly: boolean;
	// Bevy's StandardMaterial.uv_transform, scrolled by Heaps' UVScroll on the frame's time (M36).
	uvTransform: boolean;
	// Back faces sample the texture at view slot BACK_VIEW_SLOT through their own UV transform.
	backTexture: boolean;
	// Discards a pixel whose noise texel (DISSOLVE_VIEW_SLOT) is below the material's threshold,
	// and paints the band just above it in an edge colour.
	dissolve: boolean;
	emissive: boolean;
	normalMap: boolean;
	skinned: boolean;
	// The skin's joints are read from one storage buffer at the instance's joint offset, in place of
	// the per-draw palette block.
	jointStorage: boolean;
	normalMrt: boolean;
	// Lights the surface with Heaps' direct BRDF (pbrDirect in shader3d.ms) from the material's
	// metalness, roughness and occlusion (PBR_* below) instead of the legacy lambert.
	pbr: boolean;
	pbrMaps: boolean;
	// Samples the occlusion map at the mesh's second uv set (MeshData.hasUvB), as Bevy's
	// occlusion_channel Uv1.
	occlusionUvB: boolean;
	// Heaps' Parallax as PbrMaterial adds it: the UV steps along the view, in the normal map's
	// tangent basis, until it passes the height in the pbr-maps texture's alpha.
	parallax: boolean;
	// Heaps' ColorMatrix then ColorAdd on the surface colour before lighting, from floats appended
	// after the key's own block (COLOR_TRANSFORM_*), as Bevy's ExtendedMaterial appends its own.
	colorTransform: boolean;
	// Heaps' CubeMap: the surface colour times a cube texel read along the normal, or with
	// `cubeReflection` along the view reflected in it, from the material's cube at
	// REFLECTION_VIEW_SLOT and sampler REFLECTION_SAMPLER_SLOT.
	cubeMap: boolean;
	cubeReflection: boolean;
	// A mip bias on the base and normal textures, from one float appended after the key's own block
	// (LOD_BIAS_*): Bevy's `mip_bias` read by `textureSampleBias`, Heaps' Texture.lodBias held per
	// material.
	lodBias: boolean;
	// Heaps' SpecularTexture on a textured pbr key: the specular tint times a texel of the
	// material's 2d texture at SPECULAR_VIEW_SLOT and sampler SPECULAR_SAMPLER_SLOT, the slots a
	// cube map reads; a cube map is never pbr, so no key reads both.
	specularTexture: boolean;
	// Heaps' forward specular (h3d/shader/DirLight.hx, PointLight.hx enableSpecular, BaseMesh.hx
	// specularColor * specularAmount and specularPower): each light adds its colour times the
	// material's specular colour times pow(max(dot(reflect(-l, n), v), 0), power), from one vec4
	// appended after the plain block (FORWARD_SPECULAR_*).
	forwardSpecular: boolean;
}

export function of(this typeof ProgramKey, program: Program): ProgramKey {
	return {
		program: program, preset: Preset.Core, premultiplied: false, cutout: false, shadowed: false,
		shadowPcf5: false, noRecordMaps: false, pointLightsOnly: false,
		uvTransform: false, backTexture: false,
		dissolve: false, emissive: false,
		normalMap: false, skinned: false, jointStorage: false, normalMrt: false, pbr: false, pbrMaps: false,
		occlusionUvB: false, parallax: false, colorTransform: false, cubeMap: false,
		cubeReflection: false, lodBias: false, specularTexture: false, forwardSpecular: false,
	};
}

function stopOnFeature(this key: ProgramKey, feature: string): ProgramKey {
	console.log(`void3d: ${key.describe()} has no ${feature} variant`);
	unreachable;
}

export function withPremultiplied(this key: ProgramKey): ProgramKey {
	if (key.program != Program.Billboard && key.program != Program.ParticleVisual &&
		key.program != Program.SoftParticle) {
		key.stopOnUntextured("premultiplied");
	}
	return { ...key, premultiplied: true };
}

export function withCutout(this key: ProgramKey): ProgramKey {
	const cuts: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured || key.program == Program.Billboard ||
		key.program == Program.Particle || key.program == Program.ParticleVisual;
	if (!cuts) { return key.stopOnFeature("cutout"); }
	return { ...key, cutout: true };
}

// Heaps' receiveShadows adds its shadow shader to the main pass, lit or not (Material.hx:95-105).
export function withShadowed(this key: ProgramKey): ProgramKey {
	const receives: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!receives) { return key.stopOnFeature("shadowed"); }
	return { ...key, shadowed: true };
}

function stopOnUntextured(this key: ProgramKey, feature: string): ProgramKey {
	const textured: boolean =
		key.program == Program.LitTextured || key.program == Program.UnlitTextured;
	if (!textured) { return key.stopOnFeature(feature); }
	return key;
}

// A pbr key reads the UV transform in its own block, so it never takes the moving one.
export function withUvTransform(this key: ProgramKey): ProgramKey {
	if (key.pbr) { return key.stopOnFeature("uv transform"); }
	return { ...key.stopOnUntextured("uv transform"), uvTransform: true };
}

export function withBackTexture(this key: ProgramKey): ProgramKey {
	if (key.pbrMaps) { return key.stopOnFeature("back texture"); }
	return { ...key.stopOnUntextured("back texture"), backTexture: true };
}

export function withDissolve(this key: ProgramKey): ProgramKey {
	if (key.pbrMaps) { return key.stopOnFeature("dissolve"); }
	return { ...key.stopOnUntextured("dissolve"), dissolve: true };
}

function stopOnNotLitTextured(this key: ProgramKey, feature: string): ProgramKey {
	if (key.program != Program.LitTextured) { return key.stopOnFeature(feature); }
	return key;
}

export function withEmissive(this key: ProgramKey): ProgramKey {
	return { ...key.stopOnNotLitTextured("emissive"), emissive: true };
}

export function withSkin(this key: ProgramKey): ProgramKey {
	if (key.program != Program.Lit && key.program != Program.LitTextured &&
		key.program != Program.UnlitTextured && key.program != Program.Outline) {
		return key.stopOnFeature("skinning");
	}
	return { ...key, skinned: true };
}

// The key of a skinned `key` whose joints sit in the one joint buffer, when the build declares it.
export function jointsStoredOf(this key: ProgramKey): ProgramKey | null {
	if (!key.skinned || key.jointStorage) { return null; }
	const stored: ProgramKey = { ...key, jointStorage: true };
	return declares(stored) ? stored : null;
}

export function withNormalMap(this key: ProgramKey): ProgramKey {
	return { ...key.stopOnNotLitTextured("normal map"), normalMap: true };
}

export function withPbr(this key: ProgramKey): ProgramKey {
	if ((key.program != Program.Lit && key.program != Program.LitTextured) || key.moves()) {
		return key.stopOnFeature("pbr");
	}
	return { ...key, pbr: true };
}

export function withPbrMaps(this key: ProgramKey): ProgramKey {
	if (!key.pbr || key.program != Program.LitTextured || key.backTexture || key.dissolve) {
		return key.stopOnFeature("pbr maps");
	}
	return { ...key, pbrMaps: true };
}

export function withOcclusionUvB(this key: ProgramKey): ProgramKey {
	if (!key.pbrMaps) { return key.stopOnFeature("second uv set"); }
	return { ...key, occlusionUvB: true };
}

export function withParallax(this key: ProgramKey): ProgramKey {
	if (!key.pbrMaps || !key.normalMap) { return key.stopOnFeature("parallax"); }
	return { ...key, parallax: true };
}

export function withColorTransform(this key: ProgramKey): ProgramKey {
	const surface: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!surface || key.moves() || key.emissive) { return key.stopOnFeature("colour transform"); }
	return { ...key, colorTransform: true };
}

// Only the plain textured lit and unlit programs in the colour pass: the pbr, moving, emissive and
// colour-transform blocks have no variant that carries the bias, and a cutout's caster would cut at
// another level than the colour pass.
export function withLodBias(this key: ProgramKey): ProgramKey {
	const textured: boolean = key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!textured || key.preset != Preset.Core || key.pbr || key.moves() || key.emissive ||
		key.colorTransform || key.cutout || key.cubeMap || key.premultiplied || key.skinned) {
		return key.stopOnFeature("mip bias");
	}
	return { ...key, lodBias: true };
}

export function withCubeMap(this key: ProgramKey, reflection: boolean): ProgramKey {
	const surface: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!surface || key.colorTransform || key.specularTexture) {
		return key.stopOnFeature("cube map");
	}
	return { ...key, cubeMap: true, cubeReflection: reflection };
}

export function withSpecularTexture(this key: ProgramKey): ProgramKey {
	if (!key.pbr || key.program != Program.LitTextured || key.cubeMap) {
		return key.stopOnFeature("specular texture");
	}
	return { ...key, specularTexture: true };
}

// Only the lit programs on the plain block: the pbr path has its own specular, and the moving,
// emissive, colour-transform and mip-bias blocks have no variant that carries this one.
export function withForwardSpecular(this key: ProgramKey): ProgramKey {
	const lit: boolean = key.program == Program.Lit || key.program == Program.LitTextured;
	if (!lit || key.pbr || key.moves() || key.emissive || key.colorTransform || key.lodBias) {
		return key.stopOnFeature("forward specular");
	}
	return { ...key, forwardSpecular: true };
}

export function withNormalMrt(this key: ProgramKey): ProgramKey {
	const mesh: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!mesh || key.preset != Preset.Core) { return key.stopOnFeature("normal MRT"); }
	return { ...key, normalMrt: true };
}

// Any of the three reads the moving material block (MOVING_* below).
export function moves(this key: ProgramKey): boolean {
	return key.uvTransform || key.backTexture || key.dissolve;
}

export function withPreset(this key: ProgramKey, preset: Preset): ProgramKey {
	return { ...key, preset: preset };
}

// programTableData.ms's PROGRAM_KEYS are packed with the same bits, up to bit 30 of the int32.
export function bits(this key: ProgramKey): int32 {
	return (key.program as int32) | ((key.preset as int32) << 5) |
		((key.premultiplied ? 1 : 0) << 7) | ((key.cutout ? 1 : 0) << 8) |
		((key.shadowed ? 1 : 0) << 9) | ((key.uvTransform ? 1 : 0) << 10) |
		((key.backTexture ? 1 : 0) << 11) | ((key.dissolve ? 1 : 0) << 12) |
		((key.emissive ? 1 : 0) << 13) | ((key.normalMap ? 1 : 0) << 14) |
		((key.skinned ? 1 : 0) << 15) | ((key.normalMrt ? 1 : 0) << 16) |
		((key.pbr ? 1 : 0) << 17) | ((key.pbrMaps ? 1 : 0) << 18) |
		((key.occlusionUvB ? 1 : 0) << 19) | ((key.parallax ? 1 : 0) << 20) |
		((key.colorTransform ? 1 : 0) << 21) | ((key.cubeMap ? 1 : 0) << 22) |
		((key.cubeReflection ? 1 : 0) << 23) | ((key.lodBias ? 1 : 0) << 24) |
		((key.specularTexture ? 1 : 0) << 25) | ((key.forwardSpecular ? 1 : 0) << 26) |
		((key.shadowPcf5 ? 1 : 0) << 27) | ((key.jointStorage ? 1 : 0) << 28);
}

export function describe(this key: ProgramKey): string {
	const premultiplied: string = key.premultiplied ? " premultiplied" : "";
	const cutout: string = key.cutout ? " cutout" : "";
	const shadowed: string = (key.shadowed ? " shadowed" : "") + (key.shadowPcf5 ? " pcf5" : "") +
		(key.noRecordMaps ? " no-record-maps" : "") +
		(key.pointLightsOnly ? " point-lights-only" : "");
	const uv: string = key.uvTransform ? " uv-transform" : "";
	const back: string = key.backTexture ? " back-texture" : "";
	const dissolve: string = key.dissolve ? " dissolve" : "";
	const emissive: string = key.emissive ? " emissive" : "";
	const normalMap: string = key.normalMap ? " normal-map" : "";
	const skin: string = (key.skinned ? " skinned" : "") + (key.jointStorage ? " joint-storage" : "");
	const normalMrt: string = key.normalMrt ? " normal-MRT" : "";
	const pbr: string = (key.pbr ? " pbr" : "") + (key.pbrMaps ? " pbr-maps" : "") +
		(key.occlusionUvB ? " occlusion-uv-b" : "") + (key.parallax ? " parallax" : "");
	const transform: string = (key.colorTransform ? " colour-transform" : "") +
		(key.cubeMap ? (key.cubeReflection ? " cube-reflection" : " cube-map") : "") +
		(key.lodBias ? " lod-bias" : "") + (key.specularTexture ? " specular-texture" : "") +
		(key.forwardSpecular ? " forward-specular" : "");
	const features: string =
		`${premultiplied}${cutout}${shadowed}${uv}${back}${dissolve}${emissive}${normalMap}` +
		skin + normalMrt + pbr + transform;
	return `${key.preset.toString()} ${key.program.toString()}${features}`;
}

// The table's keys in ascending order beside the row each names, so a key finds its row by
// binary search. A key is an int32 of ProgramKey.bits; a negative one has run past its width.
export struct ProgramRows {
	keys: Vec<int32>;
	rows: Vec<int32>;
}

export struct ProgramTableFault {
	key: int32;
	twice: boolean;
}

// The position `key` has, or would take, in the ascending `keys`.
function rankOf(keys: Readonly<Span<int32>>, key: int32): int32 {
	let low: int32 = 0;
	let high: int32 = keys.length as int32;
	while (low < high) {
		const middle: int32 = low + (high - low) / 2;
		if (keys[middle] < key) { low = middle + 1; } else { high = middle; }
	}
	return low;
}

export function programRowsOf(
	declared: Readonly<Span<int32>>,
): Result<ProgramRows, ProgramTableFault> {
	let sorted: ProgramRows = { keys: [], rows: [] };
	for (let row = 0; row < (declared.length as int32); row++) {
		const key: int32 = declared[row];
		if (key < 0) { return Result.err({ key: key, twice: false }); }
		const at: int32 = rankOf(sorted.keys, key);
		if (at < (sorted.keys.length as int32) && sorted.keys[at] == key) {
			return Result.err({ key: key, twice: true });
		}
		sorted.keys.push(key);
		sorted.rows.push(row);
		for (let i = (sorted.keys.length as int32) - 1; i > at; i--) {
			sorted.keys[i] = sorted.keys[i - 1];
			sorted.rows[i] = sorted.rows[i - 1];
		}
		sorted.keys[at] = key;
		sorted.rows[at] = row;
	}
	return Result.ok(sorted);
}

// The row `key` names in `table`, -1 when it names none.
export function rowOf(table: ProgramRows, key: int32): int32 {
	const at: int32 = rankOf(table.keys, key);
	if (at < (table.keys.length as int32) && table.keys[at] == key) { return table.rows[at]; }
	return -1;
}

function indexPrograms(): ProgramRows {
	const sorted: Result<ProgramRows, ProgramTableFault> = programRowsOf(PROGRAM_KEYS);
	if (sorted.ok) { return sorted.value; }
	const twice: string = sorted.error.twice ? " twice" : "";
	console.log(`void3d: programTableData.ms declares key ${sorted.error.key}${twice}`);
	unreachable;
}

const programRows: ProgramRows = indexPrograms();

export function declares(key: ProgramKey): boolean {
	return programRow(key) >= 0;
}

function stopOnUndeclared(this key: ProgramKey): int32 {
	console.log(`void3d: no program declared for ${key.describe()} (src/void3d/programKeys.txt)`);
	unreachable;
}

let askedKey: int32 = -1;
let askedRow: int32 = -1;

// The row of programKeys.txt a declared key is drawn with, -1 when none declares it. A frame asks
// for the materials of one program in a row, so the last answer is kept.
export function programRow(key: ProgramKey): int32 {
	const asked: int32 = key.bits();
	if (asked != askedKey) {
		askedRow = rowOf(programRows, asked);
		askedKey = asked;
	}
	return askedRow;
}

// The door id of programKeys.txt row `row`.
export function doorProgramOfRow(row: int32): int32 {
	return programBase + row;
}

// The door id of one of void3d's programs / layouts.
export function doorProgram(key: ProgramKey): int32 {
	const row: int32 = programRow(key);
	if (row < 0) { return key.stopOnUndeclared(); }
	return key.noRecordMaps || key.pointLightsOnly ? frameProgram(key, row) : programBase + row;
}

// Metal and D3D12 ship compiled bytecode, so a program linked at run time would compile its text
// on the frame that first draws it; they keep the whole program.
export function linksWhileRunning(): boolean {
	const target: ShaderTarget = buildTarget();
	return target != ShaderTarget.Msl && target != ShaderTarget.Hlsl5;
}

const framePrograms: Map<int32, int32> = new Map();

function frameSlot(key: ProgramKey, row: int32): int32 {
	return row * 4 + (key.noRecordMaps ? 1 : 0) + (key.pointLightsOnly ? 2 : 0);
}

// The door id doorProgram(key) answers, without building: -1 for a frame-light variant not yet
// linked, which doorProgram would build first.
export function builtDoorProgram(key: ProgramKey): int32 {
	const row: int32 = programRow(key);
	if (row < 0) { return key.stopOnUndeclared(); }
	if (!key.noRecordMaps && !key.pointLightsOnly) { return programBase + row; }
	const held = framePrograms.get(frameSlot(key, row));
	return held !== undefined ? held : -1;
}

// Row `row` linked without what `key` says the frame's lights lack, registered at its first draw
// on the row's own layout.
function frameProgram(key: ProgramKey, row: int32): int32 {
	const slot: int32 = frameSlot(key, row);
	const held = framePrograms.get(slot);
	return held !== undefined ? held : linkFrameProgram(key, row, slot);
}

function linkFrameProgram(key: ProgramKey, row: int32, slot: int32): int32 {
	let features: string[] = [];
	if (key.noRecordMaps) { features.push("NO_RECORD_MAPS"); }
	if (key.pointLightsOnly) { features.push("POINT_LIGHTS_ONLY"); }
	const made: GPUShaderModuleDescriptor = programModuleFor(row, buildTarget(), features);
	const id: int32 = doorRegisterPrograms((index: int32): GPUShaderModuleDescriptor => made,
		[layoutBase + PROGRAM_LAYOUTS[row]]);
	framePrograms.set(slot, id);
	return id;
}

// `key` as a frame draws it whose lights name a spot map, cube map or cookie only when
// `recordMaps`, and hold a spot, capsule or rectangle only when `shapedLights`.
export function forFrameLights(
	key: ProgramKey, recordMaps: boolean, shapedLights: boolean,
): ProgramKey {
	const lit: boolean = key.program == Program.Lit || key.program == Program.LitTextured;
	if (!lit || key.preset != Preset.Core || !linksWhileRunning()) { return key; }
	return { ...key, noRecordMaps: !recordMaps, pointLightsOnly: !shapedLights };
}

export function doorLayout(layout: VertexLayout): int32 {
	return layoutBase + (layout as int32);
}

export enum ProgramError {
	NotDrawn,
	BlockShort,
	// The material's appMaterial family names no program for the row it would be drawn with.
	AppMaterialRow,
}

export function residentOf(this key: ProgramKey): ProgramKey | null {
	if (key.program != Program.Lit || key.skinned) { return null; }
	const resident: ProgramKey = { ...key, program: Program.LitResident };
	return declares(resident) ? resident : null;
}

// Drawn only by drawScreen, through its own material, over a whole target.
export function isScreenProgram(program: Program): boolean {
	return match (program) {
		Program.Lit | Program.Particle | Program.Billboard | Program.ParticleVisual => false,
		Program.LitTextured | Program.UnlitTextured | Program.Decal | Program.Line => false,
		Program.Outline | Program.LitResident | Program.SoftParticle => false,
		Program.Copy | Program.Post | Program.Blit => true,
		Program.BloomDownsampleFirst | Program.BloomDownsample | Program.BloomUpsample => true,
		Program.OutlineMask | Program.OutlineMix | Program.OutlineWidth => true,
		Program.Sao | Program.Blur | Program.Fxaa | Program.ColorMatrix => true,
	};
}

// Whether skins are drawn from the one joint buffer. A scene kept with no device draws nothing, and
// GLES 3.0 has no storage in the vertex stage.
export function storesJoints(): boolean {
	return hasDevice() && hasFeature(Feature.VertexStorage);
}

// `key` as a frame draws it: a skinned one reads the joint buffer where the device stores joints.
// An app family builds no VERTEX_STORAGE row (rowStages), so its skins keep a palette block a draw.
export function withStoredJoints(this key: ProgramKey, appFamily: int32): ProgramKey {
	if (!key.skinned || appFamily != 0 || !storesJoints()) { return key; }
	const stored: ProgramKey | null = key.jointsStoredOf();
	return stored === null ? key : stored;
}

// What a renderer of `preset` draws for a material's key: the same key in its preset, when the
// build declares it. A material names the core's scene programs; a screen program is drawn only
// by drawScreen, through its own material. With no shadow map in the frame a receiver draws
// unshadowed, as DirShadow's `enable` constant compiles the sampling away; `sunPcf5` is whether
// the frame's sun map samples with ShadowSamplingKind.Pcf5.
export function drawnIn(
	key: ProgramKey,
	preset: Preset,
	shadowMap: boolean,
	normalMrt: boolean = false,
	sunPcf5: boolean = false,
): Result<ProgramKey, ProgramError> {
	const screen: boolean = isScreenProgram(key.program);
	if (screen || key.preset != Preset.Core || preset == Preset.Shadow) {
		return Result.err(ProgramError.NotDrawn);
	}
	const drawn: ProgramKey = {
		...key.withPreset(preset), shadowed: key.shadowed && shadowMap,
		shadowPcf5: key.shadowed && shadowMap && sunPcf5, normalMrt: normalMrt,
	};
	if (!declares(drawn)) { return Result.err(ProgramError.NotDrawn); }
	return Result.ok(drawn);
}

// Depth output has no colour, so premultiplied input and shadow receiving do not reach it; a
// dissolve cuts depth as it cuts colour. A cut reads its texel at the UV the colour program
// reads it at, so a cutout keeps its UV features, a pbr one's being in the pbr block; one that no
// caster is declared for is refused as not cast rather than cut at the wrong texel.
export function castIn(key: ProgramKey): Result<ProgramKey, ProgramError> {
	if (key.preset != Preset.Core) { return Result.err(ProgramError.NotDrawn); }
	const cast: ProgramKey = {
		...key.withPreset(Preset.Shadow), premultiplied: false, shadowed: false, shadowPcf5: false,
		uvTransform: key.uvTransform && key.cutout, backTexture: key.backTexture && key.cutout,
		emissive: false, normalMrt: false, pbrMaps: false,
		pbr: key.pbr && key.cutout && key.program == Program.LitTextured,
		parallax: key.parallax && key.cutout, colorTransform: false, cubeMap: false,
		cubeReflection: false, lodBias: false, specularTexture: false, forwardSpecular: false,
	};
	if (!declares(cast)) { return Result.err(ProgramError.NotDrawn); }
	return Result.ok(cast);
}

// Vertex buffer layouts vertexLayouts.ms describes, then MeshInstances: a stream of the
// instance rows a mesh layout reads in slot 1, which no program reads as its mesh.
export enum VertexLayout {
	Lit,
	Particle,
	Billboard,
	Fullscreen,
	LitTextured,
	LitTexturedTangent,
	SkinLit,
	SkinLitTextured,
	SkinLitTexturedTangent,
	ParticleVisual,
	LitTexturedUvB,
	LitTexturedTangentUvB,
	SkinLitTexturedUvB,
	SkinLitTexturedTangentUvB,
	LitResident,
	MeshInstances,
}

export function vertexLayoutOf(program: ProgramKey): VertexLayout {
	return (doorProgramLayout(doorProgram(program)) - layoutBase) as VertexLayout;
}

export function drawsQuads(layout: VertexLayout): boolean {
	return match (layout) {
		VertexLayout.Lit => false,
		VertexLayout.Particle => true,
		VertexLayout.Billboard => true,
		VertexLayout.ParticleVisual => true,
		VertexLayout.Fullscreen => false,
		VertexLayout.LitTextured => false,
		VertexLayout.LitTexturedTangent => false,
		VertexLayout.MeshInstances | VertexLayout.LitResident => false,
		VertexLayout.SkinLit | VertexLayout.SkinLitTextured |
			VertexLayout.SkinLitTexturedTangent => false,
		VertexLayout.LitTexturedUvB | VertexLayout.LitTexturedTangentUvB |
			VertexLayout.SkinLitTexturedUvB | VertexLayout.SkinLitTexturedTangentUvB => false,
	};
}

// The mesh layouts, whose draws read one instance row each from slot 1 (vertexLayouts.ms
// mesh).
export function readsInstanceRows(layout: VertexLayout): boolean {
	return match (layout) {
		VertexLayout.Lit | VertexLayout.LitTextured | VertexLayout.LitTexturedTangent => true,
		VertexLayout.LitResident => true,
		VertexLayout.SkinLit | VertexLayout.SkinLitTextured |
			VertexLayout.SkinLitTexturedTangent => true,
		VertexLayout.LitTexturedUvB | VertexLayout.LitTexturedTangentUvB |
			VertexLayout.SkinLitTexturedUvB | VertexLayout.SkinLitTexturedTangentUvB => true,
		VertexLayout.Particle | VertexLayout.Billboard | VertexLayout.ParticleVisual => false,
		VertexLayout.Fullscreen | VertexLayout.MeshInstances => false,
	};
}

// Uniform block slots and sizes in floats, from the `@binding` blocks in shader3d.ms.
export const SKIN_UNIFORM_SLOT: int32 = 7;
export const SKIN_UNIFORM_LENGTH: int32 = 768;
export const VERTEX_UNIFORM_SLOT: int32 = 0;
export const VERTEX_UNIFORM_LENGTH: int32 = 28;
export const LIGHT_UNIFORM_SLOT: int32 = 1;
// Laid out as shader3d.ms LightParams: ambient, dirLight, dirColor, then the clusters, then the
// cookie spot. ambient.w and dirColor.w name the records that cast the spot map and the cube map,
// as record + 1 (0 none); LIGHT_COOKIE names the cookie spot the same way, followed by its
// texture's id (store, index, generation), and the renderer writes LIGHT_COOKIE_MATRIX.
export const LIGHT_SPOT_CASTER: int32 = 3;
export const LIGHT_CUBE_CASTER: int32 = 11;
export const LIGHT_CLUSTER_GRID: int32 = 12;
export const LIGHT_CLUSTER_FACTORS: int32 = 16;
export const LIGHT_CLUSTER_VIEW: int32 = 20;
export const LIGHT_CLUSTER_SCREEN: int32 = 24;
export const LIGHT_COOKIE: int32 = 28;
export const LIGHT_COOKIE_MATRIX: int32 = 32;
// The directional lights after the sun (scene.ms collectLightsFor): their count, then up to
// LIGHT_FILL_MAX directions toward the light with power, then their colours.
export const LIGHT_DIR_COUNT: int32 = 48;
export const LIGHT_FILL_LIGHTS: int32 = 52;
export const LIGHT_FILL_COLORS: int32 = 80;
export const LIGHT_FILL_MAX: int32 = 7;
export const LIGHT_UNIFORM_LENGTH: int32 = 108;
// A positioned light's record, following the block in collectLights' span: position and power,
// colour and range, then shapeA..shapeD (kind in shapeA.w; a point light reads no shape).
export const LIGHT_RECORD_TEXELS: int32 = 6;
export const LIGHT_RECORD_LENGTH: int32 = LIGHT_RECORD_TEXELS * 4;
export const LIGHT_RECORD_COLOR: int32 = 4;
export const LIGHT_RECORD_SHAPE: int32 = 8;
export const LIGHT_KIND_POINT: float32 = 0.0;
export const LIGHT_KIND_SPOT: float32 = 1.0;
export const LIGHT_KIND_RECTANGLE: float32 = 2.0;
export const LIGHT_KIND_CAPSULE: float32 = 3.0;
// The scene's shadow block (binding=5), laid out as shader3d.ms ShadowParams: the sun's cascades,
// then the shadowing spot's part, then the cube's. A part nobody wrote is zero and shades nothing.
export const SHADOW_UNIFORM_SLOT: int32 = 5;
export const SHADOW_CASCADE_FAR: int32 = 64;
export const SHADOW_CASCADE_INFO: int32 = 68;
export const SHADOW_CASCADE_VIEW: int32 = 72;
// Each part's PCF scale in texels (h3d.pass.Shadows pcfScale), 0 for one compared texel.
export const SHADOW_CASCADE_FILTER: int32 = 76;
export const SHADOW_CASCADE_NORMAL_BIAS: int32 = SHADOW_CASCADE_FILTER + 1;
export const SHADOW_SPOT_BASE: int32 = 80;
export const SHADOW_SPOT_LENGTH: int32 = 24;
export const SHADOW_SPOT_BIAS: int32 = SHADOW_SPOT_BASE + 16;
export const SHADOW_SPOT_OPACITY: int32 = SHADOW_SPOT_BASE + 17;
export const SHADOW_SPOT_FILTER: int32 = SHADOW_SPOT_BASE + 19;
export const SHADOW_SPOT_NORMAL_BIAS: int32 = SHADOW_SPOT_BASE + 20;
export const SHADOW_SPOT_POSITION: int32 = SHADOW_SPOT_BASE + 21;
export const SHADOW_CUBE_FACES: int32 = 6;
export const SHADOW_CUBE_BASE: int32 = SHADOW_SPOT_BASE + SHADOW_SPOT_LENGTH;
export const SHADOW_CUBE_BIAS: int32 = SHADOW_CUBE_BASE + SHADOW_CUBE_FACES * 16;
export const SHADOW_CUBE_OPACITY: int32 = SHADOW_CUBE_BIAS + 1;
export const SHADOW_CUBE_FILTER: int32 = SHADOW_CUBE_BIAS + 3;
export const SHADOW_CUBE_POSITION: int32 = SHADOW_CUBE_BIAS + 4;
export const SHADOW_CUBE_RANGE: int32 = SHADOW_CUBE_POSITION + 4;
export const SHADOW_CUBE_NORMAL_BIAS: int32 = SHADOW_CUBE_RANGE + 2;
export const SHADOW_UNIFORM_LENGTH: int32 = SHADOW_CUBE_RANGE + 4;
// The shadow maps' view and sampler slots (dirShadow's `binding=`), past a material's: the sun's
// map, then the spot's, then the cube's, which reads with the spot's sampler.
export const SHADOW_VIEW_SLOT: int32 = 4;
export const SHADOW_SAMPLER_SLOT: int32 = 2;
export const SPOT_SHADOW_VIEW_SLOT: int32 = 6;
export const SPOT_SHADOW_SAMPLER_SLOT: int32 = 3;
export const CUBE_SHADOW_VIEW_SLOT: int32 = 12;
// The slots a shadowed program reads the scene's maps at, which no material binds.
export const SHADOW_SCENE_VIEWS: uint32 =
	(1 << (SHADOW_VIEW_SLOT as uint32)) | (1 << (SPOT_SHADOW_VIEW_SLOT as uint32)) |
	(1 << (CUBE_SHADOW_VIEW_SLOT as uint32));
export const SHADOW_SCENE_SAMPLERS: uint32 =
	(1 << (SHADOW_SAMPLER_SLOT as uint32)) | (1 << (SPOT_SHADOW_SAMPLER_SLOT as uint32));
// The environment's cubes (shader3d.ms pbrEnvironmentLight), which a pbr program reads and the
// scene binds: an environment's, or a black cube when none is attached.
export const ENV_DIFFUSE_VIEW_SLOT: int32 = 7;
export const ENV_SPECULAR_VIEW_SLOT: int32 = 8;
export const ENV_SAMPLER_SLOT: int32 = 4;
export const ENV_SCENE_VIEWS: uint32 =
	(1 << (ENV_DIFFUSE_VIEW_SLOT as uint32)) | (1 << (ENV_SPECULAR_VIEW_SLOT as uint32));
export const ENV_SCENE_SAMPLERS: uint32 = 1 << (ENV_SAMPLER_SLOT as uint32);
export const LIGHT_RECORDS_VIEW_SLOT: int32 = 9;
export const CLUSTER_RECORDS_VIEW_SLOT: int32 = 10;
export const CLUSTER_INDICES_VIEW_SLOT: int32 = 11;
export const CLUSTER_SAMPLER_SLOT: int32 = 5;
// The cookie spot's texture (shader3d.ms cookieAt), read wherever the clustered lights are: the
// light's own, or a clear texel when no spot has one.
export const COOKIE_VIEW_SLOT: int32 = 13;
export const COOKIE_SAMPLER_SLOT: int32 = 6;
export const CLUSTER_SCENE_VIEWS: uint32 = (1 << (LIGHT_RECORDS_VIEW_SLOT as uint32)) |
	(1 << (CLUSTER_RECORDS_VIEW_SLOT as uint32)) | (1 << (CLUSTER_INDICES_VIEW_SLOT as uint32)) |
	(1 << (COOKIE_VIEW_SLOT as uint32));
export const CLUSTER_SCENE_SAMPLERS: uint32 =
	(1 << (CLUSTER_SAMPLER_SLOT as uint32)) | (1 << (COOKIE_SAMPLER_SLOT as uint32));
// The scene's depth as a texture (Heaps' `depthMap` global), bound only while the decals and the
// soft particles draw.
export const SCENE_DEPTH_VIEW_SLOT: int32 = 14;
export const SCENE_DEPTH_SAMPLER_SLOT: int32 = 7;
// A material's cube (Heaps' CubeMap `texture`), a raw view and sampler of the material, past the
// slots the scene binds.
export const REFLECTION_VIEW_SLOT: int32 = 15;
export const REFLECTION_SAMPLER_SLOT: int32 = 8;
export const SPECULAR_VIEW_SLOT: int32 = REFLECTION_VIEW_SLOT;
export const SPECULAR_SAMPLER_SLOT: int32 = REFLECTION_SAMPLER_SLOT;
export const SCENE_DEPTH_SCENE_VIEWS: uint32 = 1 << (SCENE_DEPTH_VIEW_SLOT as uint32);
export const SCENE_DEPTH_SCENE_SAMPLERS: uint32 = 1 << (SCENE_DEPTH_SAMPLER_SLOT as uint32);
// A decal's block (decalParams in shader3d.ms): the tint (gamma-encoded rgba), then
// DecalOverlay's fadeStart, fadeEnd, fadePower and emissive, then its CENTERED, GAMMA_CORRECT
// and AUTO_ALPHA constants as 1 or 0 (h3d/shader/pbr/VolumeDecal.hx:68-128), then 1 where the
// decal draws before the tone map and goes through it as the lit colour does (the GammaCorrect
// shader PbrMaterial adds to a BeforeTonemappingDecal, PbrMaterial.hx:245-256), then
// BaseDecal's normalFadeStart and normalFadeEnd and its USE_NORMAL_FADE as 1 or 0.
export const DECAL_UNIFORM_LENGTH: int32 = 16;
export const DECAL_COLOR: int32 = 0;
export const DECAL_FADE_START: int32 = 4;
export const DECAL_FADE_END: int32 = 5;
export const DECAL_FADE_POWER: int32 = 6;
export const DECAL_EMISSIVE: int32 = 7;
export const DECAL_CENTERED: int32 = 8;
export const DECAL_GAMMA_CORRECT: int32 = 9;
export const DECAL_AUTO_ALPHA: int32 = 10;
export const DECAL_TONE_MAPPED: int32 = 11;
export const DECAL_NORMAL_FADE_START: int32 = 12;
export const DECAL_NORMAL_FADE_END: int32 = 13;
export const DECAL_NORMAL_FADE: int32 = 14;
// The line program's block (shader3d.ms LineParams), read by its vertex stage: LineShader's
// width and lengthScale and the target's pixelSize, then the camera's zNear and zFar, then the
// material colour.
export const LINE_UNIFORM_LENGTH: int32 = 12;
export const LINE_WIDTH: int32 = 0;
export const LINE_LENGTH_SCALE: int32 = 1;
export const LINE_PIXEL_SIZE: int32 = 2;
export const LINE_NEAR: int32 = 4;
export const LINE_FAR: int32 = 5;
export const LINE_COLOR: int32 = 8;
// The SAO program's block (post3d.ms SaoParams) at the screen slot, then its views: the depth and
// the normal target read through the point sampler, the noise through its own.
export const SAO_UNIFORM_SLOT: int32 = 0;
export const SAO_UNIFORM_LENGTH: int32 = 40;
export const SAO_INVERSE_VIEW_PROJ: int32 = 0;
export const SAO_VIEW_DEPTH: int32 = 16;
export const SAO_RADIUS: int32 = 20;
export const SAO_TAPS: int32 = 24;
export const SAO_NOISE: int32 = 28;
export const SAO_EYE: int32 = 32;
export const SAO_FADE: int32 = 36;
export const SAO_DEPTH_VIEW_SLOT: int32 = 0;
export const SAO_NORMAL_VIEW_SLOT: int32 = 1;
export const SAO_NOISE_VIEW_SLOT: int32 = 2;
export const SAO_POINT_SAMPLER_SLOT: int32 = 0;
export const SAO_NOISE_SAMPLER_SLOT: int32 = 1;
// A moving key's block (movingMaterialParams / movingUnlitMaterialParams in shader3d.ms):
// its program's block, then eleven vec4 at movingBase(key) plus these offsets, whichever of the
// features the key reads. UV transform: Bevy's Affine2, the 2x2 matrix by columns, then
// the translation and Heaps' UVScroll speed in UV units per second of the frame's time.
export const MOVING_UV_MATRIX: int32 = 0;
export const MOVING_UV_OFFSET: int32 = 4;
export const MOVING_UV_SCROLL: int32 = 6;
// The back face's own UV transform, unscrolled: matrix by columns, then translation.
export const MOVING_BACK_UV_MATRIX: int32 = 8;
export const MOVING_BACK_UV_OFFSET: int32 = 12;
// Dissolve: the threshold (0 dissolves nothing, past 1 everything) and the edge band's width in
// noise units, then the edge colour (gamma-encoded rgb; its alpha mixes it over the shaded colour).
export const MOVING_DISSOLVE_THRESHOLD: int32 = 16;
export const MOVING_DISSOLVE_EDGE_WIDTH: int32 = 17;
export const MOVING_DISSOLVE_EDGE_COLOR: int32 = 20;
// A UV-transform key's flipbook, Heaps' AnimatedTexture over the moved UV: the grid's columns and
// rows, the frame count (0 leaves the base texture unanimated) and frames per second, then the
// start time in the frame's seconds, the start frame, 1 to loop (else hold the last frame) and 1
// to mix the next frame in by the fraction elapsed.
export const MOVING_FLIPBOOK_COLUMNS: int32 = 24;
export const MOVING_FLIPBOOK_ROWS: int32 = 25;
export const MOVING_FLIPBOOK_FRAMES: int32 = 26;
export const MOVING_FLIPBOOK_SPEED: int32 = 27;
export const MOVING_FLIPBOOK_START_TIME: int32 = 28;
export const MOVING_FLIPBOOK_START_FRAME: int32 = 29;
export const MOVING_FLIPBOOK_LOOP: int32 = 30;
export const MOVING_FLIPBOOK_BLEND: int32 = 31;
// A UV-transform key's distance fade, Heaps' DistanceFade on the distance to the camera: alpha
// rises from 0 to 1 between the near start and end and falls back to 0 between the far start and
// end. A side whose end is not past its start is unfaded.
export const MOVING_FADE_NEAR_START: int32 = 32;
export const MOVING_FADE_NEAR_END: int32 = 33;
export const MOVING_FADE_FAR_START: int32 = 34;
export const MOVING_FADE_FAR_END: int32 = 35;
// A UV-transform key's colour key, Heaps' ColorKey: a texel within 1e-5 of this rgba (squared)
// is discarded. An alpha of 0 leaves the texture unkeyed.
export const MOVING_COLOR_KEY: int32 = 36;
// A UV-transform key's sine wave, Heaps' SinusDeform: u moves by the amplitude times the sine of
// v times the frequency plus the frame's time times the speed. An amplitude of 0 leaves u alone.
export const MOVING_SINUS_SPEED: int32 = 40;
export const MOVING_SINUS_FREQUENCY: int32 = 41;
export const MOVING_SINUS_AMPLITUDE: int32 = 42;
export const MOVING_LENGTH: int32 = 44;
export const MOVING_MATERIAL_UNIFORM_LENGTH: int32 = MATERIAL_UNIFORM_LENGTH + MOVING_LENGTH;
export const MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH: int32 =
	UNLIT_MATERIAL_UNIFORM_LENGTH + MOVING_LENGTH;
// The back texture shares the base texture's sampler; the noise has a sampler of its own.
export const BACK_VIEW_SLOT: int32 = 1;
export const DISSOLVE_VIEW_SLOT: int32 = 2;
export const DISSOLVE_SAMPLER_SLOT: int32 = 1;
export const EMISSIVE_VIEW_SLOT: int32 = 3;
export const NORMAL_VIEW_SLOT: int32 = 5;
export const METAL_ROUGH_VIEW_SLOT: int32 = 1;
export const OCCLUSION_VIEW_SLOT: int32 = 2;
// An emissive key's block ends in one vec4: the emitted colour, gamma-encoded, and at
// EMISSIVE_STRENGTH the factor it is scaled by in linear light (KHR_materials_emissive_strength).
export const EMISSIVE_COLOR: int32 = 0;
export const EMISSIVE_STRENGTH: int32 = 3;
export const EMISSIVE_LENGTH: int32 = 4;
// The scene's frame block (binding=6, shader3d.ms FrameParams): Heaps' `global.time`
// in seconds at FRAME_TIME, read by a key with a UV transform or a flipbook, and at
// FRAME_EXPOSURE the linear multiplier every scene program's colour is exposed by (toneMap); at
// FRAME_LINEAR 1 when the pass draws into an HDR target, where every scene program writes its
// colour linear and unexposed; at FRAME_TONE_MODE the curve (renderer.ms ToneMode) the exposed
// colour goes through.
export const FRAME_UNIFORM_SLOT: int32 = 6;
export const FRAME_UNIFORM_LENGTH: int32 = 12;
export const FRAME_TIME: int32 = 0;
export const FRAME_EXPOSURE: int32 = 1;
export const FRAME_LINEAR: int32 = 2;
export const FRAME_TONE_MODE: int32 = 3;
// The camera's world position at FRAME_CAMERA_POSITION (xyz): the view vector of a pbr key, as
// Heaps' PropsDefinition `cameraPosition`; in its w, 1 where the backend stores clip depth 0..1 and
// 0 where it maps -1..1 into the depth buffer (the door's depthZeroToOne), read by a decal.
export const FRAME_CAMERA_POSITION: int32 = 4;
export const FRAME_DEPTH_ZERO_TO_ONE: int32 = 7;
// The attached environment (renderer.ms attachEnvironment), as Heaps' Renderer.hx:715-723 loads
// pbrIndirect: irrPower (the power squared), irrSpecularLevels, and the cosine and sine of its
// rotation; a power of 0 lights a pbr key by the flat ambient instead.
export const FRAME_ENV_POWER: int32 = 8;
export const FRAME_ENV_LEVELS: int32 = 9;
export const FRAME_ENV_COS: int32 = 10;
export const FRAME_ENV_SIN: int32 = 11;

// Read by the outline's vertex stage: size in world units along the normal, distance as a
// fraction of clip w toward the camera, colour gamma-encoded rgba.
export const OUTLINE_UNIFORM_LENGTH: int32 = 8;
export const OUTLINE_SIZE: int32 = 0;
export const OUTLINE_DISTANCE: int32 = 1;
export const OUTLINE_COLOR: int32 = 4;

// A pbr key's block (pbrMaterialParams in shader3d.ms): the lit block, then one vec4 holding
// metalness, roughness and occlusion, all in 0..1, at PBR_VALUES = MATERIAL_UNIFORM_LENGTH for
// every pbr key, then the UV transform laid out as MOVING_UV_*, which every pbr key reads as
// Bevy's StandardMaterial reads its uv_transform, then a parallax key's step count at
// PBR_PARALLAX_STEPS, then the specular response at PBR_SPECULAR. It is part of the key's own block, so
// emissiveBase starts after it: an emitting key adds the emissive vec4 at emissiveBase
// (pbrEmissiveMaterialParams).
// Heaps' defaults (PbrMaterial props): 0, 1 and 1; a block is zero-filled,
// so material.ms pbrDefaults writes them, because roughness 0 has no valid BRDF.
export const PBR_VALUES: int32 = MATERIAL_UNIFORM_LENGTH;
export const PBR_METALNESS: int32 = PBR_VALUES;
export const PBR_ROUGHNESS: int32 = PBR_VALUES + 1;
export const PBR_OCCLUSION: int32 = PBR_VALUES + 2;
export const PBR_OCCLUSION_STRENGTH: int32 = PBR_VALUES + 3;
export const PBR_UV_MATRIX: int32 = PBR_VALUES + 4;
export const PBR_UV_OFFSET: int32 = PBR_VALUES + 8;
export const PBR_UV_SCROLL: int32 = PBR_VALUES + 10;
// PbrMaterial.parallaxSteps (PbrMaterial.hx:84,361): the layers at a grazing view, 0 for Heaps'
// 24, a whole number up to the 255 its editor offers (PbrMaterial.hx:570). Heaps compiles a
// program per count; a block float keeps one per key.
export const PBR_PARALLAX_STEPS: int32 = PBR_VALUES + 12;
// Bevy's StandardMaterial specular_tint (linear rgb) at PBR_SPECULAR and reflectance at
// PBR_REFLECTANCE: a dielectric reflects F0 = 0.16 * (tint * reflectance)^2 head-on
// (pbr_functions.wesl:278-285), so white and 0.5, which pbrBlock writes, are Heaps' 0.04.
export const PBR_SPECULAR: int32 = PBR_VALUES + 16;
export const PBR_REFLECTANCE: int32 = PBR_VALUES + 19;
export const PBR_MATERIAL_UNIFORM_LENGTH: int32 = MATERIAL_UNIFORM_LENGTH + 20;

// Where a moving key's own floats start in its material block.
export function movingBase(key: ProgramKey): int32 {
	if (key.pbr) { return PBR_MATERIAL_UNIFORM_LENGTH; }
	return key.program == Program.UnlitTextured ?
		UNLIT_MATERIAL_UNIFORM_LENGTH : MATERIAL_UNIFORM_LENGTH;
}
export function emissiveBase(key: ProgramKey): int32 {
	return movingBase(key) + (key.moves() ? MOVING_LENGTH : 0);
}

// A colour-transform key's floats at colorTransformBase(key) plus these: Heaps' ColorMatrix
// (ColorMatrix.hx:8-14) as Mat4.writeTo writes its rows, then ColorAdd's rgb (ColorAdd.hx:8-12).
export const COLOR_TRANSFORM_MATRIX: int32 = 0;
export const COLOR_TRANSFORM_ADD: int32 = 16;
export const COLOR_TRANSFORM_LENGTH: int32 = 20;

export function colorTransformBase(key: ProgramKey): int32 {
	return emissiveBase(key) + (key.emissive ? EMISSIVE_LENGTH : 0);
}

// A mip-bias key's one vec4 at lodBiasBase(key): the bias in levels in x, 0 sampling as
// `textureSample` does and +2 reading two levels coarser. A key with the bias has none of the
// features that append before it, so it follows the plain block.
export const LOD_BIAS_VALUE: int32 = 0;
export const LOD_BIAS_LENGTH: int32 = 4;

export function lodBiasBase(key: ProgramKey): int32 {
	return colorTransformBase(key) + (key.colorTransform ? COLOR_TRANSFORM_LENGTH : 0);
}

// A forward-specular key's one vec4 after its plain block: the specular colour times the amount
// in rgb, the power in w (Heaps' BaseMesh specColor and specPower).
export const FORWARD_SPECULAR_COLOR: int32 = 0;
export const FORWARD_SPECULAR_POWER: int32 = 3;
export const FORWARD_SPECULAR_LENGTH: int32 = 4;

export function forwardSpecularBase(key: ProgramKey): int32 {
	return lodBiasBase(key) + (key.lodBias ? LOD_BIAS_LENGTH : 0);
}

// Floats of the block `program` declares at `slot`, 0 for none, read off its shader desc.
export function uniformBlockLength(program: ProgramKey, slot: int32): int32 {
	return doorUniformBlockBytes(doorProgram(program), slot) / 4;
}

// Bit n set when `program` samples a texture at view slot n (textureSlotMask) or declares
// sampler slot n (samplerSlotMask), read off its shader desc.
export function textureSlotMask(program: ProgramKey): uint32 {
	return doorTextureSlotMask(doorProgram(program));
}

export function samplerSlotMask(program: ProgramKey): uint32 {
	return doorSamplerSlotMask(doorProgram(program));
}

// Floats per element of vertex buffer `buffer` of `layout`, as vertexLayouts.ms describes it.
export function layoutFloats(layout: VertexLayout, buffer: int32): int32 {
	return doorLayoutFloats(doorLayout(layout), buffer);
}

export function layoutPerInstance(layout: VertexLayout, buffer: int32): boolean {
	return doorLayoutPerInstance(doorLayout(layout), buffer);
}

// PipelineBuilder.lookup, on void3d's own enums: the key and the cache are the door's.
export function pipelineFor(
	cache: PipelineCache,
	program: ProgramKey,
	layout: VertexLayout,
	indexed: boolean,
	state: RenderState,
	targets: TargetLayout,
	format: IndexType = IndexType.Uint16,
): uint32 {
	return pipelineForIds(
		cache,
		doorProgram(program),
		doorLayout(layout),
		indexed,
		state,
		targets,
		format,
	);
}


export {
	GPU_STREAM_HAS_RECORD,
	makeVertexBuffer,
	makeIndexBuffer,
	makeIndexBuffer32,
	makeDrawRecord,
	makeGpuStreamBuffer,
	makeStreamBuffer,
	drawCounted,
	drawIndirect,
	makeTransientBuffer,
	updateBuffer,
	updateBufferRange,
	appendBuffer,
	destroyBuffer,
	applyPipeline,
	applyBindings,
	applyUniforms,
	uniformStamp,
	draw,
} from "../gpu/draw";

export function makeImage(rgba: Readonly<Span<uint32>>, width: int32, height: int32): uint32 {
	return doorMakeImage(rgba, width, height);
}

// An RGBA8 image the CPU rewrites with updateImage; its pixels start undefined.
export function makeDynamicImage(width: int32, height: int32): uint32 {
	return doorMakeTexture(width, height, PixelFormat.Rgba8 as int32, []);
}

// One update per image per frame, before any pass samples it, as sokol allows; `rgba` shorter
// than the image is ignored.
export function updateImage(image: uint32, rgba: Readonly<Span<uint32>>): void {
	if (doorImageAlive(image) == 0) { return; }
	const texels = (doorTextureWidth(image) as int64) * (doorTextureHeight(image) as int64);
	if ((rgba.length as int64) < texels) { return; }
	doorUpdateTextureOf(image, rgba[0..texels]);
}

export function destroyImage(image: uint32): void { doorDestroyImage(image); }
