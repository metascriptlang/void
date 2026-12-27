import { stop } from "../stop";
import {
	Program,
	ProgramKey,
	ProgramError,
	drawnIn,
	withStoredJoints,
	VertexLayout,
	SKIN_UNIFORM_SLOT,
	vertexLayoutOf,
	drawsQuads,
	VERTEX_UNIFORM_SLOT,
	LIGHT_UNIFORM_SLOT,
	CLUSTER_SCENE_VIEWS,
	CLUSTER_SCENE_SAMPLERS,
	SHADOW_UNIFORM_SLOT,
	FRAME_UNIFORM_SLOT,
	ENV_SCENE_VIEWS,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
	ENV_SCENE_SAMPLERS,
	MOVING_UV_SCROLL,
	MOVING_FLIPBOOK_FRAMES,
	MOVING_SINUS_SPEED,
	MOVING_SINUS_AMPLITUDE,
	MOVING_FADE_NEAR_START,
	MOVING_FADE_NEAR_END,
	MOVING_FADE_FAR_START,
	MOVING_FADE_FAR_END,
	MOVING_FLIPBOOK_SPEED,
	PBR_UV_SCROLL,
	movingBase,
	SHADOW_SCENE_VIEWS,
	SHADOW_SCENE_SAMPLERS,
	SCENE_DEPTH_SCENE_VIEWS,
	SCENE_DEPTH_SCENE_SAMPLERS,
	uniformBlockLength,
	textureSlotMask,
	samplerSlotMask,
	programRow,
	Preset,
} from "../gpu3d";
import { familyOf, programFor } from "../appMaterial";
import {
	Material,
	Phase,
	UniformBlock,
	MATERIAL_TEXTURE_ROLES,
	viewSlotOf,
	samplerSlotOf,
	leavesUnset,
	rawSampler,
	rawView,
	textureOf,
	isTonePhase,
} from "../material";
import { isTexture } from "../texture";
import { UNIFORM_SLOTS } from "../../gpu/door";
import { Blend } from "../../gpu/state";
import {
	DrawContext,
	MeshId,
	MaterialId,
	slotBit,
	hasMaterial,
	keepsItsTexture,
	keepsItsUniforms,
	isQuadShaped,
	DrawItem,
	NO_MESH,
	NO_MATERIAL,
	validSkin,
	validRange,
	validInstances,
	hasMesh,
	logicalElementCount,
} from "../draw";
import { DirShadowMap, ShadowSamplingKind, castsAll } from "../dirShadowMap";
import { ItemCulls } from "../itemCull";
import { RendererError, materialError, meshError, castError } from "./errors";
import { Renderer } from "./state";
import { shadowOwner } from "./shadows";
import { NO_SAMPLER, NO_VIEW } from "../../gpu/handles";

export struct ItemsChecked {
	readsTime: boolean;
	softParticles: boolean;
}

function stopOnCullRows(rows: int32, items: int32): void {
	stop(`beginFrame got ${rows} cull rows for ${items} ` +
		"items; the rows describe the items their owner's refresh wrote");
}

export function checkItems(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	culls: ItemCulls | null,
): Result<ItemsChecked, RendererError> {
	const context: DrawContext = renderer.context;
	const shadowed: boolean = shadowOwner(renderer) !== null;
	let checkedMesh: MeshId = NO_MESH;
	let checkedMaterial: MaterialId = NO_MATERIAL;
	let checked: ProgramKey = ProgramKey.of(Program.Lit);
	let checkedTotal: int32 = 0;
	let readsTime: boolean = false;
	let decal: boolean = false;
	let decalAfterToneMap: boolean = false;
	let tonePhase: boolean = false;
	let soft: boolean = false;
	while ((renderer.pairs.length as int32) < (context.materials.length as int32)) {
		renderer.pairs.push(ProgramKey.of(Program.Lit));
	}
	if (culls !== null && (culls.rows.length as int32) != (items.length as int32)) {
		stopOnCullRows(culls.rows.length as int32, items.length as int32);
	}
	const byPair: boolean = culls !== null && culls.itemChecks == 0;
	if (culls !== null && byPair) {
		for (let p = 0; p < (culls.pairs.length as int32); p++) {
			if (culls.pairs[p].rows == 0) { continue; }
			const mesh: MeshId = culls.pairs[p].mesh;
			const material: MaterialId = culls.pairs[p].material;
			if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
			const pair: ProgramKey = try pairProgram(renderer, mesh, material, shadowed);
			renderer.pairs[material.index] = pair;
			readsTime = readsTime || readsFrameTime(context, material.index, pair);
			const phase: Phase = context.materials[material.index].phase;
			decal = decal || phase == Phase.Decal;
			decalAfterToneMap = decalAfterToneMap || phase == Phase.DecalAfterToneMap;
			tonePhase = tonePhase || isTonePhase(phase);
			soft = soft || pair.program == Program.SoftParticle;
			if (pair.skinned) { return Result.err(RendererError.SkinPose); }
		}
	}
	const checkedItems: int32 = byPair ? 0 : items.length as int32;
	for (let i = 0; i < checkedItems; i++) {
		const mesh: MeshId = items[i].mesh;
		const material: MaterialId = items[i].material;
		const known: boolean = mesh == checkedMesh && material == checkedMaterial;
		if (!known) {
			if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
			checkedTotal = context.logicalElementCount(mesh.index);
		}
		if (!items[i].validRange(checkedTotal)) { return Result.err(RendererError.DrawRange); }
		if (!known) {
			checked = try pairProgram(renderer, mesh, material, shadowed);
			checkedMesh = mesh;
			checkedMaterial = material;
			renderer.pairs[material.index] = checked;
			readsTime = readsTime || readsFrameTime(context, material.index, checked);
			const phase: Phase = context.materials[material.index].phase;
			decal = decal || phase == Phase.Decal;
			decalAfterToneMap = decalAfterToneMap || phase == Phase.DecalAfterToneMap;
			tonePhase = tonePhase || isTonePhase(phase);
			soft = soft || checked.program == Program.SoftParticle;
		}
		if (!items[i].validSkin(checked)) { return Result.err(RendererError.SkinPose); }
		if (!items[i].validInstances(context, checked)) {
			return Result.err(RendererError.Instances);
		}
	}
	if ((decal || decalAfterToneMap) && renderer.preset == Preset.PixelArt) {
		return Result.err(RendererError.DecalPreset);
	}
	if (tonePhase && renderer.preset == Preset.PixelArt) {
		return Result.err(RendererError.TonePhasePreset);
	}
	return Result.ok({ readsTime: readsTime, softParticles: soft });
}

function castRefusal(
	shadow: DirShadowMap | null,
	items: Readonly<Span<DrawItem>>,
): RendererError | null {
	if (shadow === null) { return null; }
	const cast: Result<int32, ProgramError> = shadow.castsAll(items);
	return cast.ok ? null : castError(cast.error);
}

export function castersRefusal(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
): RendererError | null {
	return castRefusal(renderer.shadow, items) ?? castRefusal(renderer.spotShadow, items) ??
		castRefusal(renderer.cubeShadow, items);
}

// The program `material` draws `mesh` with this frame, once the pair passes every check
// beginFrame makes of a mesh and a material together.
function pairProgram(
	renderer: Renderer,
	mesh: MeshId,
	id: MaterialId,
	shadowed: boolean,
): Result<ProgramKey, RendererError> {
	const context: DrawContext = renderer.context;
	if (!context.hasMaterial(id)) { return Result.err(materialError(context, id)); }
	const material: Borrow<Material> = context.materials[id.index];
	if (material.pass.stencil !== null && !renderer.depthStencil) {
		return Result.err(RendererError.StencilTarget);
	}
	const sun: DirShadowMap | null = renderer.shadow;
	const withNormals: boolean =
		renderer.normalMrt && material.phase == Phase.Opaque && !material.program.pbr;
	const drawn: Result<ProgramKey, ProgramError> = drawnIn(material.program, renderer.preset,
		shadowed, withNormals,
		sun !== null && sun.samplingKind == ShadowSamplingKind.Pcf5);
	if (!drawn.ok) { return Result.err(RendererError.ProgramNotDrawn); }
	const key: ProgramKey = drawn.value.withStoredJoints(material.appFamily);
	if (material.appFamily != 0 && familyOf(material.appFamily).programFor(programRow(key)) < 0) {
		return Result.err(RendererError.AppMaterialRow);
	}
	if ((key.pbr || key.cubeReflection) && renderer.cameraPosition === null) {
		return Result.err(RendererError.CameraPosition);
	}
	if (!context.keepsItsUniforms(id)) { return Result.err(RendererError.UniformsReplaced); }
	if (!context.keepsItsTexture(id)) { return Result.err(RendererError.TextureReplaced); }
	if (!blockFits(key, context.materials[id.index].uniforms)) {
		return Result.err(RendererError.MaterialBlock);
	}
	const drawnLayout: VertexLayout = vertexLayoutOf(key);
	const views: uint32 = textureSlotMask(key);
	const samplers: uint32 = samplerSlotMask(key);
	const bound: Borrow<Material> = context.materials[id.index];
	if (renderer.cameraPosition === null && fadesWithDistance(context, id.index, key)) {
		return Result.err(RendererError.CameraPosition);
	}
	if (key.program == Program.SoftParticle) {
		if (bound.phase != Phase.Alpha && bound.phase != Phase.Additive) {
			return Result.err(RendererError.SoftParticlePhase);
		}
		if (!key.premultiplied && bound.pass.blendSource != Blend.SourceAlpha) {
			return Result.err(RendererError.SoftParticleBlend);
		}
	}
	const layout: VertexLayout = context.meshes[mesh.index].layout;
	if (layout != drawnLayout) { return Result.err(RendererError.VertexLayout); }
	if (drawsQuads(layout) && !context.meshes[mesh.index].isQuadShaped()) {
		return Result.err(RendererError.QuadMesh);
	}
	if (!texturesFit(key, views, samplers, bound)) {
		return Result.err(RendererError.MaterialTexture);
	}
	return Result.ok(key);
}

export function fadesWithDistance(context: DrawContext, index: int32, key: ProgramKey): boolean {
	if (!key.uvTransform) { return false; }
	const at: int32 = context.materials[index].uniforms.offset + movingBase(key);
	const near: boolean = context.uniforms.values[at + MOVING_FADE_NEAR_END] >
		context.uniforms.values[at + MOVING_FADE_NEAR_START];
	return near || context.uniforms.values[at + MOVING_FADE_FAR_END] >
		context.uniforms.values[at + MOVING_FADE_FAR_START];
}

export function readsFrameTime(context: DrawContext, index: int32, key: ProgramKey): boolean {
	if (!key.uvTransform && !key.pbr) { return false; }
	const block: UniformBlock = context.materials[index].uniforms;
	const scroll: int32 = key.pbr ? PBR_UV_SCROLL : movingBase(key) + MOVING_UV_SCROLL;
	const at: int32 = block.offset + scroll;
	if (context.uniforms.values[at] != 0.0 || context.uniforms.values[at + 1] != 0.0) {
		return true;
	}
	if (key.pbr) { return false; }
	const moving: int32 = block.offset + movingBase(key);
	if (context.uniforms.values[moving + MOVING_FLIPBOOK_FRAMES] > 0.0 &&
		context.uniforms.values[moving + MOVING_FLIPBOOK_SPEED] != 0.0) {
		return true;
	}
	return context.uniforms.values[moving + MOVING_SINUS_AMPLITUDE] != 0.0 &&
		context.uniforms.values[moving + MOVING_SINUS_SPEED] != 0.0;
}

// The one block a material brings for `program`: the slot it declares that is neither pass-wide
// nor the skin pose, at the length its shader declares; none when it declares no such slot.
function blockFits(program: ProgramKey, block: UniformBlock): boolean {
	let own: int32 = -1;
	for (let slot = 0; slot < UNIFORM_SLOTS; slot++) {
		const passWide: boolean = slot == VERTEX_UNIFORM_SLOT || slot == LIGHT_UNIFORM_SLOT ||
			slot == SHADOW_UNIFORM_SLOT || slot == FRAME_UNIFORM_SLOT;
		if (passWide || slot == SKIN_UNIFORM_SLOT ||
			uniformBlockLength(program, slot) == 0) {
			continue;
		}
		if (own >= 0) { return false; }
		own = slot;
	}
	if (own < 0) { return block.length == 0; }
	return block.slot == own && block.length == uniformBlockLength(program, own);
}

// Every texture view and sampler `program` declares is bound on `material`, each by one field: a
// raw view or sampler, or a context texture's role, or by the stand-in of a role left unset. The
// shadow map's are the scene's to bind for a shadowed program, the clustered lights' for every
// program and the scene depth for a decal and a soft particle.
function texturesFit(
	program: ProgramKey,
	declaredViews: uint32,
	declaredSamplers: uint32,
	material: Material,
): boolean {
	const readsDepth: boolean =
		program.program == Program.Decal || program.program == Program.SoftParticle;
	const sceneViews: uint32 = CLUSTER_SCENE_VIEWS | (readsDepth ? SCENE_DEPTH_SCENE_VIEWS : 0) |
		(program.shadowed ? SHADOW_SCENE_VIEWS : 0) | (program.pbr ? ENV_SCENE_VIEWS : 0);
	const sceneSamplers: uint32 = CLUSTER_SCENE_SAMPLERS |
		(readsDepth ? SCENE_DEPTH_SCENE_SAMPLERS : 0) |
		(program.shadowed ? SHADOW_SCENE_SAMPLERS : 0) | (program.pbr ? ENV_SCENE_SAMPLERS : 0);
	const views: uint32 = declaredViews & ~sceneViews;
	const samplers: uint32 = declaredSamplers & ~sceneSamplers;
	let boundViews: uint32 = 0;
	let boundSamplers: uint32 = 0;
	for (let slot = 0; slot < 4; slot++) {
		if (material.rawView(slot) != NO_VIEW) { boundViews = boundViews | slotBit(slot); }
	}
	for (let slot = 0; slot < 2; slot++) {
		if (material.rawSampler(slot) != NO_SAMPLER) {
			boundSamplers = boundSamplers | slotBit(slot);
		}
	}
	if (material.rawView(REFLECTION_VIEW_SLOT) != NO_VIEW) {
		boundViews = boundViews | slotBit(REFLECTION_VIEW_SLOT);
	}
	if (material.rawSampler(REFLECTION_SAMPLER_SLOT) != NO_SAMPLER) {
		boundSamplers = boundSamplers | slotBit(REFLECTION_SAMPLER_SLOT);
	}
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		if (!material.textureOf(role).isTexture()) { continue; }
		const view: uint32 = slotBit(viewSlotOf(role));
		const sampler: int32 = samplerSlotOf(role);
		const read: uint32 = slotBit(sampler >= 0 ? sampler : 0);
		if ((boundViews & view) != 0 || (views & view) == 0 || (samplers & read) == 0) {
			return false;
		}
		boundViews = boundViews | view;
		if (sampler >= 0) {
			if ((boundSamplers & read) != 0) { return false; }
			boundSamplers = boundSamplers | read;
		}
	}
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const view: uint32 = slotBit(viewSlotOf(role));
		if (!material.leavesUnset(role) || (views & ~boundViews & view) == 0) { continue; }
		boundViews = boundViews | view;
		const sampler: int32 = samplerSlotOf(role);
		if (sampler >= 0) { boundSamplers = boundSamplers | slotBit(sampler); }
	}
	return (views & ~boundViews) == 0 && (samplers & ~boundSamplers) == 0;
}
