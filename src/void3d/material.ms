// Port of h3d.mat.Material, reduced to what a fixed sokol-shdc program needs: the program,
// its main pass render state and phase, the textures it samples and its own uniform values.
//
// Uniform values live in the DrawContext's pool (draw.ms), a Vec<float32> allocated once;
// a material holds the block's position in it, so materials stay plain values in a table.

import { registerStockGroup } from "./stockRows";
import { stop } from "./stop";
import { AppMaterialFamily, blockSlot } from "./appMaterial";
import { RenderState, Face } from "../gpu/state";
import { MaterialKind } from "./materialKind";
import {
	ShadowCasting,
	ShadowCulling,
	MaterialDescription,
	castsShadowsByDefault,
	receivesShadowsByDefault,
} from "./materialDescription";
import { Program, ProgramKey } from "./gpu3d";
import { TextureId, NO_TEXTURE } from "./texture";
import { Phase, passFor, phaseFor } from "./material/phase";
export { MaterialKind } from "./materialKind";
export { ShadowCasting, ShadowCulling } from "./materialDescription";
export {
	Phase,
	isDecalPhase,
	isTonePhase,
	isLatePhase,
	DEFAULT_ALPHA_KILL,
	passFor,
	phaseFor,
	alphaKillFor,
} from "./material/phase";
export {
	namesTexture,
	MATERIAL_TEXTURE_ROLES,
	NORMAL_TEXTURE_ROLE,
	textureOf,
	viewSlotOf,
	samplerSlotOf,
	leavesUnset,
	colorRole,
	rawView,
	rawSampler,
} from "./material/textureRoles";
export {
	movingDefaults,
	pbrBlock,
	appendColorTransform,
	appendLodBias,
	appendForwardSpecular,
} from "./material/keyBlocks";
import { ImageViewId, NO_SAMPLER, NO_VIEW, SamplerId } from "../gpu/handles";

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
	texture0: ImageViewId;
	texture1: ImageViewId;
	texture2: ImageViewId;
	texture3: ImageViewId;
	texture5: ImageViewId;
	// Heaps' CubeMap `texture`: a cube view at REFLECTION_VIEW_SLOT, read with sampler8 at
	// REFLECTION_SAMPLER_SLOT, by a key with cubeMap.
	texture15: ImageViewId;
	sampler0: SamplerId;
	sampler1: SamplerId;
	sampler8: SamplerId;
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
	stop(`MaterialKind.AlphaKill for ${program.toString()}, which has no cutout`);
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
	registerStockGroup("*", "CORE", "CUTOUT");
	registerStockGroup("*", "SHADOW", "CUTOUT");
	return materialOfKind(program, kind);
}

// ofKind for void's own callers, which register the rows they draw.
export function materialOfKind(program: Program, kind: MaterialKind): Material {
	const key: ProgramKey =
		kind == MaterialKind.AlphaKill ? cutoutOf(program) : ProgramKey.of(program);
	const lit: boolean = receivesShadowsByDefault(program);
	const faces: RenderState = culledByDefault(program) ?
		RenderState.defaults() : RenderState.defaults().withCulling(Face.None);
	const material: Material = Material.keyed(key, passFor(kind, faces), phaseFor(kind));
	const cast: ShadowCasting =
		castsShadowsByDefault(program) ? ShadowCasting.On : ShadowCasting.Off;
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
export function withSegments(
	this material: Material,
	family: AppMaterialFamily,
	block: UniformBlock,
): Material {
	if (block.slot != family.blockSlot()) {
		stop(`withSegments: ${family.name}'s block is at slot ` +
			`${family.blockSlot()}, the block given is at ${block.slot}`);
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
	registerStockGroup("*", "CORE", "-");
	registerStockGroup("*", "SHADOW", "-");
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
		texture0: NO_VIEW,
		texture1: NO_VIEW,
		texture2: NO_VIEW,
		texture3: NO_VIEW,
		texture5: NO_VIEW,
		texture15: NO_VIEW,
		sampler0: NO_SAMPLER,
		sampler1: NO_SAMPLER,
		sampler8: NO_SAMPLER,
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
