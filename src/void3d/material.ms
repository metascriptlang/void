// Port of h3d.mat.Material, reduced to what a fixed sokol-shdc program needs: the program,
// its main pass render state and phase, the textures it samples and its own uniform values.
//
// Uniform values live in the DrawContext's pool (draw.ms), a Vec<float32> allocated once;
// a material holds the block's position in it, so materials stay plain values in a table.

import { AppMaterialFamily, blockSlot } from "./appMaterial";
import { RenderState, BlendMode, Face } from "../gpu/state";
import { MaterialKind } from "./materialKind";
export { MaterialKind } from "./materialKind";
import {
	ShadowCasting,
	ShadowCulling,
	MaterialDescription,
	castsShadowsByDefault,
	receivesShadowsByDefault,
} from "./materialDescription";
export { ShadowCasting, ShadowCulling } from "./materialDescription";
import {
	Program,
	ProgramKey,
	MOVING_UV_MATRIX,
	MOVING_BACK_UV_MATRIX,
	MATERIAL_COLOR,
	BACK_VIEW_SLOT,
	DISSOLVE_VIEW_SLOT,
	DISSOLVE_SAMPLER_SLOT,
	EMISSIVE_VIEW_SLOT,
	NORMAL_VIEW_SLOT,
	METAL_ROUGH_VIEW_SLOT,
	OCCLUSION_VIEW_SLOT,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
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
} from "./gpu3d";
import { Mat4, Vec3 } from "../math/math3d";
import { PbrProperties, PbrResponseError, PBR_DEFAULT_REFLECTANCE } from "./pbrResponse";
import { TextureId, NO_TEXTURE } from "./texture";

// Which of the renderer's pass lists draws the material: the passes h3d.scene.fwd.Renderer
// draws, in this order ("default", "alpha" back to front, "additive"), then the decals of
// h3d.scene.pbr.Renderer, drawn by drawDecals with the scene depth as a texture and no depth
// attachment: Decal, "beforeTonemappingDecal" over the lit colour (Renderer.hx:864), and
// DecalAfterToneMap, "afterTonemappingDecal" over the tone-mapped one (Renderer.hx:873). Then the
// lists drawn with the scene depth attached and tested: BeforeToneMap, "beforeTonemapping" over the
// lit colour, AfterToneMap, "afterTonemapping" over the tone-mapped one, and Overlay, "overlay"
// last (Renderer.hx:702-717).
export enum Phase {
	Opaque,
	Alpha,
	Additive,
	Decal,
	DecalAfterToneMap,
	BeforeToneMap,
	AfterToneMap,
	Overlay,
}

export function isDecalPhase(phase: Phase): boolean {
	return phase == Phase.Decal || phase == Phase.DecalAfterToneMap;
}

export function isTonePhase(phase: Phase): boolean {
	return phase == Phase.BeforeToneMap || isLatePhase(phase);
}

// The phases drawn onto the tone-mapped colour, which a scene program writes encoded and unexposed.
export function isLatePhase(phase: Phase): boolean {
	return phase == Phase.AfterToneMap || phase == Phase.Overlay;
}

// Heaps' Defaults.defaultKillAlphaThreshold, and glTF's alphaCutoff default.
export const DEFAULT_ALPHA_KILL: float32 = 0.5;

// PbrMaterial.set_blendMode: a blended mode writes no depth, so a decal or outline reading the
// scene depth sees the surface behind it; an author opts in with pass.withDepth.
export function passFor(kind: MaterialKind, base: RenderState): RenderState {
	const written: RenderState = base.withDepth(true, base.depthTest);
	const unwritten: RenderState = base.withDepth(false, base.depthTest);
	return match (kind) {
		MaterialKind.Opaque => written.withBlendMode(BlendMode.None),
		MaterialKind.AlphaKill => written.withBlendMode(BlendMode.None),
		MaterialKind.Alpha => unwritten.withBlendMode(BlendMode.Alpha),
		MaterialKind.Add => unwritten.withBlendMode(BlendMode.Add),
		MaterialKind.SoftAdd => unwritten.withBlendMode(BlendMode.SoftAdd),
	};
}

export function phaseFor(kind: MaterialKind): Phase {
	return match (kind) {
		MaterialKind.Opaque => Phase.Opaque,
		MaterialKind.AlphaKill => Phase.Opaque,
		MaterialKind.Alpha => Phase.Alpha,
		MaterialKind.Add => Phase.Additive,
		MaterialKind.SoftAdd => Phase.Additive,
	};
}

// The value the material's block holds at MATERIAL_ALPHA_KILL; 0 cuts nothing.
export function alphaKillFor(kind: MaterialKind): float32 {
	return kind == MaterialKind.AlphaKill ? DEFAULT_ALPHA_KILL : 0.0;
}

// A uniform block: `length` floats at `offset` in pool `store`, uploaded to shader slot `slot`,
// held while `generation` is the pool's for that range (uniformPool.ms).
export struct UniformBlock {
	store: int32;
	slot: int32;
	offset: int32;
	length: int32;
	generation: int32;
}

export struct TypedBlock<T> {
	block: UniformBlock;
}

export struct Material {
	program: ProgramKey;
	pass: RenderState;
	phase: Phase;
	texture0: uint32;
	texture1: uint32;
	texture2: uint32;
	texture3: uint32;
	texture5: uint32;
	// Heaps' CubeMap `texture`: a cube view at REFLECTION_VIEW_SLOT, read with sampler8 at
	// REFLECTION_SAMPLER_SLOT, by a key with cubeMap.
	texture15: uint32;
	sampler0: uint32;
	sampler1: uint32;
	sampler8: uint32;
	// Heaps' `Material.texture`: a context texture, bound at view and sampler 0 in their place.
	texture: TextureId;
	// Context textures of the moving features (M36), as Bevy's StandardMaterial names each map
	// by handle: the back faces' texture at BACK_VIEW_SLOT, read with the base texture's sampler,
	// and the dissolve's noise at DISSOLVE_VIEW_SLOT with its own sampler.
	backTexture: TextureId;
	dissolveTexture: TextureId;
	// M37's maps, read with the base texture's sampler at EMISSIVE_VIEW_SLOT and NORMAL_VIEW_SLOT.
	emissiveTexture: TextureId;
	normalTexture: TextureId;
	metalRoughTexture: TextureId;
	occlusionTexture: TextureId;
	uniforms: UniformBlock;
	// An appMaterial family's id (appMaterial.ms), 0 for none: the material draws that family's
	// program for the row its key is drawn with, and binds `appBlock` at the family's block slot.
	appFamily: int32;
	appBlock: UniformBlock;
	// Bound at the family's view slots in its segments' declaration order; segment sampler k reads
	// with appTextures[k]'s sampler, as a Bevy AsBindGroup handle binds its image and sampler.
	appTextures: Vec<TextureId>;
	// h3d.mat.Pass.layer: a list draws lower layers first, before any other order it has.
	layer: int32;
	castShadows: ShadowCasting;
	shadowCulling: ShadowCulling;
	// Drawn into a Static or Mixed shadow map's cached part, not its per-frame one.
	staticShadows: boolean;
}

export const NO_UNIFORMS: UniformBlock = { store: 0, slot: 0, offset: 0, length: 0, generation: 0 };

function cutoutOf(program: Program): ProgramKey {
	return match (program) {
		Program.Lit => ProgramKey.of(program).withCutout(),
		Program.LitTextured => ProgramKey.of(program).withCutout(),
		Program.UnlitTextured => ProgramKey.of(program).withCutout(),
		Program.Billboard => ProgramKey.of(program).withCutout(),
		Program.Particle => ProgramKey.of(program).withCutout(),
		Program.ParticleVisual => ProgramKey.of(program).withCutout(),
		Program.Copy => stopOnNoCutout(program),
		Program.Post => stopOnNoCutout(program),
		Program.Blit => stopOnNoCutout(program),
		Program.BloomDownsampleFirst => stopOnNoCutout(program),
		Program.BloomDownsample => stopOnNoCutout(program),
		Program.BloomUpsample => stopOnNoCutout(program),
		Program.OutlineMask => stopOnNoCutout(program),
		Program.OutlineMix => stopOnNoCutout(program),
		Program.OutlineWidth => stopOnNoCutout(program),
		Program.Decal => stopOnNoCutout(program),
		Program.Sao => stopOnNoCutout(program),
		Program.Blur => stopOnNoCutout(program),
		Program.Line => stopOnNoCutout(program),
		Program.Fxaa => stopOnNoCutout(program),
		Program.ColorMatrix => stopOnNoCutout(program),
		Program.Outline => stopOnNoCutout(program),
		Program.LitResident => ProgramKey.of(program).withCutout(),
		Program.SoftParticle => stopOnNoCutout(program),
	};
}

function stopOnNoCutout(program: Program): ProgramKey {
	console.log(`void3d: MaterialKind.AlphaKill for ${program.toString()}, which has no cutout`);
	unreachable;
}

// Material.create's default props cast and receive shadows (`shadows: true`), except
// particles3D's; here every program with a shadow-pass output casts and every lit one receives.
// Material.getDefaultProps("particles3D") has `culling: false` beside `shadows: false`
// (h3d/mat/Material.hx:240-246): the quads of a particle or a billboard are seen from either side.
function culledByDefault(program: Program): boolean {
	return program != Program.Billboard && program != Program.Particle &&
		program != Program.ParticleVisual && program != Program.SoftParticle &&
		program != Program.Line;
}

// The caller writes alphaKillFor(kind) into the material block, as every other uniform value.
export function ofKind(this typeof Material, program: Program, kind: MaterialKind): Material {
	const key: ProgramKey =
		kind == MaterialKind.AlphaKill ? cutoutOf(program) : ProgramKey.of(program);
	const lit: boolean = receivesShadowsByDefault(program);
	const faces: RenderState = culledByDefault(program) ?
		RenderState.defaults() : RenderState.defaults().withCulling(Face.None);
	const material: Material = Material.keyed(key, passFor(kind, faces), phaseFor(kind));
	const cast: ShadowCasting = castsShadowsByDefault(program) ? ShadowCasting.On : ShadowCasting.Off;
	return material.withShadows(cast, lit);
}

// h3d.mat.Material's castShadows and receiveShadows setters.
export function withShadows(
	this material: Material,
	cast: ShadowCasting,
	receive: boolean,
): Material {
	const key: ProgramKey =
		receive ? material.program.withShadowed() : { ...material.program, shadowed: false };
	return { ...material, program: key, castShadows: cast };
}

// The material a description names, over the texture and block the host made for it.
export function described(
	this typeof Material,
	description: MaterialDescription,
	texture: TextureId,
	uniforms: UniformBlock,
): Material {
	return {
		...Material.ofKind(description.program, description.kind)
			.withShadows(description.castShadows, description.receiveShadows)
			.withStaticShadows(description.staticShadows)
			.withShadowCulling(description.shadowCulling),
		texture: texture,
		uniforms: uniforms,
	};
}

export function withStaticShadows(this material: Material, isStatic: boolean): Material {
	return { ...material, staticShadows: isStatic };
}

export function withShadowCulling(this material: Material, culling: ShadowCulling): Material {
	return { ...material, shadowCulling: culling };
}

// h3d.mat.Pass.wireframe on the material's main pass: its triangles draw as their edges. The
// shadow pass keeps its own state (`casterState`). A device without polygon-mode-line refuses the
// pipeline by name at the door (makePipeline with wireframe); there is no filled fallback.
export function withWireframe(this material: Material, wireframe: boolean): Material {
	return { ...material, pass: material.pass.withWireframe(wireframe) };
}

// The material drawn with `family`'s programs (appMaterial.ms), reading `block`, which the app
// reserved at the family's blockSlot() and writes with writeBlock.
export function withSegments(this material: Material, family: AppMaterialFamily, block: UniformBlock): Material {
	if (block.slot != family.blockSlot()) {
		console.log(`void3d: withSegments: ${family.name}'s block is at slot ${family.blockSlot()}, the block given is at ${block.slot}`);
		unreachable;
	}
	return { ...material, appFamily: family.id, appBlock: block };
}

export function withSegmentTextures(this material: Material, textures: Vec<TextureId>): Material {
	return { ...material, appTextures: textures };
}

// The culling the shadow pass draws the material with.
export function shadowFace(this material: Readonly<Material>): Face {
	return match (material.shadowCulling) {
		ShadowCulling.Main => material.pass.culling,
		ShadowCulling.None => Face.None,
		ShadowCulling.CullBack => Face.Back,
		ShadowCulling.CullFront => Face.Front,
	};
}

// A material of the core's `program` with no feature; it samples nothing and has no uniforms of
// its own: add those with spread.
export function plain(
	this typeof Material,
	program: Program,
	pass: RenderState,
	phase: Phase,
): Material {
	return Material.keyed(ProgramKey.of(program), pass, phase);
}

// The same, for any key: a preset's program or one with features.
export function keyed(
	this typeof Material,
	key: ProgramKey,
	pass: RenderState,
	phase: Phase,
): Material {
	return {
		program: key,
		pass: pass,
		phase: phase,
		texture0: 0,
		texture1: 0,
		texture2: 0,
		texture3: 0,
		texture5: 0,
		texture15: 0,
		sampler0: 0,
		sampler1: 0,
		sampler8: 0,
		texture: NO_TEXTURE,
		backTexture: NO_TEXTURE,
		dissolveTexture: NO_TEXTURE,
		emissiveTexture: NO_TEXTURE,
		normalTexture: NO_TEXTURE,
		metalRoughTexture: NO_TEXTURE,
		occlusionTexture: NO_TEXTURE,
		uniforms: NO_UNIFORMS,
		layer: 0,
		castShadows: ShadowCasting.Off,
		shadowCulling: ShadowCulling.Main,
		staticShadows: false,
	};
}

export function namesTexture(this material: Material): boolean {
	return material.texture.isTexture();
}

// A material's context textures by role: 0 `texture`, 1 `backTexture`, 2 `dissolveTexture`,
// 3 `emissiveTexture`, 4 `normalTexture`, 5 `metalRoughTexture`, 6 `occlusionTexture`.
export const MATERIAL_TEXTURE_ROLES: int32 = 7;
export const NORMAL_TEXTURE_ROLE: int32 = 4;

export function textureOf(this material: Material, role: int32): TextureId {
	if (role == 0) { return material.texture; }
	if (role == 1) { return material.backTexture; }
	if (role == 2) { return material.dissolveTexture; }
	if (role == 3) { return material.emissiveTexture; }
	if (role == NORMAL_TEXTURE_ROLE) { return material.normalTexture; }
	return role == 5 ? material.metalRoughTexture : material.occlusionTexture;
}

export function viewSlotOf(role: int32): int32 {
	if (role == 0) { return 0; }
	if (role == 1) { return BACK_VIEW_SLOT; }
	if (role == 2) { return DISSOLVE_VIEW_SLOT; }
	if (role == 3) { return EMISSIVE_VIEW_SLOT; }
	if (role == NORMAL_TEXTURE_ROLE) { return NORMAL_VIEW_SLOT; }
	return role == 5 ? METAL_ROUGH_VIEW_SLOT : OCCLUSION_VIEW_SLOT;
}

// The sampler slot a role binds its texture's sampler at; -1 for a role that reads with the base
// texture's.
export function samplerSlotOf(role: int32): int32 {
	if (role == 0) { return 0; }
	return role == 2 ? DISSOLVE_SAMPLER_SLOT : -1;
}

// Whether `role` names no texture and no raw handle at its slots, so a program that reads it takes
// the context's stand-in (draw.ms standInViewOf).
export function leavesUnset(this material: Material, role: int32): boolean {
	const sampler: int32 = samplerSlotOf(role);
	return !material.textureOf(role).isTexture() && material.rawView(viewSlotOf(role)) == 0 &&
		(sampler < 0 || material.rawSampler(sampler) == 0);
}

// The roles whose texels are colour, so their alpha must match the program's (M27); the noise,
// the normal map and the pbr maps are data.
export function colorRole(role: int32): boolean {
	return role != 2 && role < 4;
}

export function rawView(this material: Material, slot: int32): uint32 {
	if (slot == REFLECTION_VIEW_SLOT) { return material.texture15; }
	if (slot == 5) { return material.texture5; }
	if (slot > 3) { return 0; }
	if (slot == 0) { return material.texture0; }
	if (slot == 1) { return material.texture1; }
	return slot == 2 ? material.texture2 : material.texture3;
}

export function rawSampler(this material: Material, slot: int32): uint32 {
	if (slot == REFLECTION_SAMPLER_SLOT) { return material.sampler8; }
	return slot == 0 ? material.sampler0 : material.sampler1;
}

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
