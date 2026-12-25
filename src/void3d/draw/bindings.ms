import { stop } from "../stop";
import { familyOf, samplersIn, viewsIn } from "../appMaterial";
import {
	VertexLayout,
	drawsQuads,
	applyBindings,
	destroyImage,
	makeImage,
	SHADOW_VIEW_SLOT,
	SHADOW_SAMPLER_SLOT,
	SPOT_SHADOW_VIEW_SLOT,
	SPOT_SHADOW_SAMPLER_SLOT,
	CUBE_SHADOW_VIEW_SLOT,
	ENV_DIFFUSE_VIEW_SLOT,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
	ENV_SPECULAR_VIEW_SLOT,
	ENV_SAMPLER_SLOT,
	LIGHT_RECORDS_VIEW_SLOT,
	CLUSTER_RECORDS_VIEW_SLOT,
	CLUSTER_SAMPLER_SLOT,
	COOKIE_VIEW_SLOT,
	COOKIE_SAMPLER_SLOT,
	AMBIENT_OCCLUSION_VIEW_SLOT,
	SCENE_DEPTH_VIEW_SLOT,
	SCENE_DEPTH_SAMPLER_SLOT,
	NORMAL_VIEW_SLOT,
} from "../gpu3d";
import {
	contextGeneration,
	destroyView,
	makeTextureView,
	textureSlotMask as doorTextureSlotMask,
} from "../../gpu/door";
import { Texture, markSeen } from "../../gpu/texture";
import { TextureId } from "../texture";
import {
	BINDING_VERTEX_BUFFER as GPU3D_BINDING_VERTEX_BUFFER,
	BINDING_VERTEX_OFFSET as GPU3D_BINDING_VERTEX_OFFSET,
	BINDING_INDEX_BUFFER as GPU3D_BINDING_INDEX_BUFFER,
	BINDING_VIEW as GPU3D_BINDING_VIEW,
	BINDING_SAMPLER as GPU3D_BINDING_SAMPLER,
	applyStorageBindings,
} from "../../gpu/draw";
import {
	Material,
	MATERIAL_TEXTURE_ROLES,
	NORMAL_TEXTURE_ROLE,
	viewSlotOf,
	samplerSlotOf,
} from "../material";
import { RenderTarget } from "../../gpu/target";
import { GpuMesh } from "./gpuMesh";
import { MorphInstance } from "./meshTargets";
import {
	TextureStandIns,
	NO_STAND_INS,
	DrawContext,
	KEPT_ROWS_SLOT,
	MORPH_WEIGHTS_SLOT,
	MORPH_OFFSETS_SLOT,
	MORPH_DESCRIPTORS_SLOT,
	requireOpen,
} from "./context";
import { slotBit } from "./materialFits";
import { linearClampSampler } from "./samplers";
import {
	BufferId, ImageId, ImageViewId, NO_BUFFER, NO_IMAGE, NO_SAMPLER, NO_VIEW, SamplerId,
} from "../../gpu/handles";

// Godot e7cfa29 get_default_texture_id (renderer_rd/storage_rd/material_storage.cpp:1077): a
// sampler no texture is set for reads white, and a normal map's reads the flat normal.
export function makeTextureStandIns(context: DrawContext): void {
	context.requireOpen("makeTextureStandIns");
	const generation: int32 = contextGeneration();
	if (context.standIns.generation == generation) { return; }
	const whiteTexel: uint32[] = [0xFFFFFFFF];
	const flatNormalTexel: uint32[] = [0xFFFF8080];
	const white: ImageId = makeImage(whiteTexel, 1, 1);
	const flatNormal: ImageId = makeImage(flatNormalTexel, 1, 1);
	const made: TextureStandIns = {
		white: white,
		whiteView: makeTextureView(white),
		flatNormal: flatNormal,
		flatNormalView: makeTextureView(flatNormal),
		sampler: context.linearClampSampler(),
		generation: generation,
	};
	if (made.whiteView == NO_VIEW || made.flatNormalView == NO_VIEW || made.sampler == NO_SAMPLER) {
		stop("the GPU refused the 1x1 texels a material without a texture reads");
	}
	context.standIns = made;
}

export function closeStandIns(context: DrawContext): void {
	if (context.standIns.generation == contextGeneration()) {
		destroyView(context.standIns.whiteView);
		destroyView(context.standIns.flatNormalView);
		destroyImage(context.standIns.white);
		destroyImage(context.standIns.flatNormal);
	}
	context.standIns = NO_STAND_INS;
}

export function standInViewOf(this context: DrawContext, role: int32): ImageViewId {
	return role == NORMAL_TEXTURE_ROLE ?
		context.standIns.flatNormalView : context.standIns.whiteView;
}

// An hxsl global texture (Heaps' `shadow.map`) of the sun, the shadowing spot and point, the
// environment's cubes (pbrIndirect's irrDiffuse and irrSpecular), the frame's clustered
// lights (clusterFrame.ms) and, for the decals, the scene depth, bound past a material's slots.
export struct SceneTexture {
	view: ImageViewId;
	sampler: SamplerId;
	spotView: ImageViewId;
	spotSampler: SamplerId;
	cubeView: ImageViewId;
	envDiffuse: ImageViewId;
	envSpecular: ImageViewId;
	envSampler: SamplerId;
	lightRecords: ImageViewId;
	clusterRecords: ImageViewId;
	clusterSampler: SamplerId;
	cookieView: ImageViewId;
	cookieSampler: SamplerId;
	occlusion: ImageViewId;
	depthView: ImageViewId;
	depthSampler: SamplerId;
}

export const NO_SCENE_TEXTURE: SceneTexture = {
	view: NO_VIEW, sampler: NO_SAMPLER, spotView: NO_VIEW, spotSampler: NO_SAMPLER,
	cubeView: NO_VIEW, envDiffuse: NO_VIEW, envSpecular: NO_VIEW,
	envSampler: NO_SAMPLER, lightRecords: NO_VIEW, clusterRecords: NO_VIEW,
	clusterSampler: NO_SAMPLER,
	cookieView: NO_VIEW, cookieSampler: NO_SAMPLER, occlusion: NO_VIEW, depthView: NO_VIEW,
	depthSampler: NO_SAMPLER,
};

// `rows` and `rowOffset` are slot 1's buffer and byte offset, 0 for a layout that reads none.
export function bindItem(
	context: DrawContext,
	mesh: GpuMesh,
	rows: BufferId,
	rowOffset: int32,
	material: Material,
	scene: SceneTexture,
	program: int32,
	kept: BufferId = NO_BUFFER,
	morph: Readonly<MorphInstance> | null = null,
): void {
	context.bindings[GPU3D_BINDING_VERTEX_BUFFER] =
		drawsQuads(mesh.layout) ? mesh.instanceBuffer : mesh.vertexBuffer;
	context.bindings[GPU3D_BINDING_VERTEX_BUFFER + 1] = rows;
	context.bindings[GPU3D_BINDING_VERTEX_OFFSET] = rowOffset as uint32;
	context.bindings[GPU3D_BINDING_INDEX_BUFFER] = mesh.indexBuffer;
	context.bindings[GPU3D_BINDING_VIEW] = material.texture0;
	context.bindings[GPU3D_BINDING_VIEW + 1] = material.texture1;
	context.bindings[GPU3D_BINDING_VIEW + 2] = material.texture2;
	context.bindings[GPU3D_BINDING_VIEW + 3] = material.texture3;
	context.bindings[GPU3D_BINDING_SAMPLER] = material.sampler0;
	context.bindings[GPU3D_BINDING_SAMPLER + 1] = material.sampler1;
	context.bindings[GPU3D_BINDING_VIEW + NORMAL_VIEW_SLOT] = material.texture5;
	context.bindings[GPU3D_BINDING_VIEW + REFLECTION_VIEW_SLOT] = material.texture15;
	context.bindings[GPU3D_BINDING_SAMPLER + REFLECTION_SAMPLER_SLOT] = material.sampler8;
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (!texture.isTexture()) { continue; }
		context.bindings[GPU3D_BINDING_VIEW + viewSlotOf(role)] = context.viewAt(texture.index);
		const sampler: int32 = samplerSlotOf(role);
		if (sampler >= 0) {
			context.bindings[GPU3D_BINDING_SAMPLER + sampler] =
				context.textures[texture.index].sampler;
		}
	}
	if (mesh.layout != VertexLayout.Fullscreen) { bindStandIns(context, material, program); }
	context.bindings[GPU3D_BINDING_VIEW + SHADOW_VIEW_SLOT] = scene.view;
	context.bindings[GPU3D_BINDING_SAMPLER + SHADOW_SAMPLER_SLOT] = scene.sampler;
	context.bindings[GPU3D_BINDING_VIEW + SPOT_SHADOW_VIEW_SLOT] = scene.spotView;
	context.bindings[GPU3D_BINDING_SAMPLER + SPOT_SHADOW_SAMPLER_SLOT] = scene.spotSampler;
	context.bindings[GPU3D_BINDING_VIEW + CUBE_SHADOW_VIEW_SLOT] = scene.cubeView;
	context.bindings[GPU3D_BINDING_VIEW + ENV_DIFFUSE_VIEW_SLOT] = scene.envDiffuse;
	context.bindings[GPU3D_BINDING_VIEW + ENV_SPECULAR_VIEW_SLOT] = scene.envSpecular;
	context.bindings[GPU3D_BINDING_SAMPLER + ENV_SAMPLER_SLOT] = scene.envSampler;
	context.bindings[GPU3D_BINDING_VIEW + LIGHT_RECORDS_VIEW_SLOT] = scene.lightRecords;
	context.bindings[GPU3D_BINDING_VIEW + CLUSTER_RECORDS_VIEW_SLOT] = scene.clusterRecords;
	context.bindings[GPU3D_BINDING_SAMPLER + CLUSTER_SAMPLER_SLOT] = scene.clusterSampler;
	context.bindings[GPU3D_BINDING_VIEW + COOKIE_VIEW_SLOT] = scene.cookieView;
	context.bindings[GPU3D_BINDING_SAMPLER + COOKIE_SAMPLER_SLOT] = scene.cookieSampler;
	context.bindings[GPU3D_BINDING_VIEW + AMBIENT_OCCLUSION_VIEW_SLOT] = scene.occlusion;
	context.bindings[GPU3D_BINDING_VIEW + SCENE_DEPTH_VIEW_SLOT] = scene.depthView;
	context.bindings[GPU3D_BINDING_SAMPLER + SCENE_DEPTH_SAMPLER_SLOT] = scene.depthSampler;
	if (material.appFamily != 0) { bindAppTextures(context, material, program); }
	if (kept == NO_BUFFER && morph === null) {
		applyBindings(context.bindings);
		return;
	}
	context.storage[KEPT_ROWS_SLOT] = { buffer: kept, offset: 0, size: 0 };
	context.storage[MORPH_WEIGHTS_SLOT].buffer = morph === null
		? NO_BUFFER
		: context.morphs.weights.buffer;
	context.storage[MORPH_OFFSETS_SLOT].buffer = morph === null ? NO_BUFFER :
		context.morphs.slabs[morph.slab].offsets.buffer;
	context.storage[MORPH_DESCRIPTORS_SLOT].buffer = morph === null ? NO_BUFFER :
		context.morphs.descriptors.buffer;
	applyStorageBindings(context.bindings, context.storage);
}

// The base texture's sampler also reads the emissive, normal and pbr maps, so while the base is
// unset it is the first of those maps' own.
function bindStandIns(context: DrawContext, material: Material, program: int32): void {
	const read: uint32 = doorTextureSlotMask(program);
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const view: int32 = GPU3D_BINDING_VIEW + viewSlotOf(role);
		if ((read & slotBit(viewSlotOf(role))) == 0 || context.bindings[view] != 0 ||
			!material.leavesUnset(role)) {
			continue;
		}
		context.bindings[view] = context.standInViewOf(role);
		const sampler: int32 = samplerSlotOf(role);
		if (sampler < 0) { continue; }
		context.bindings[GPU3D_BINDING_SAMPLER + sampler] =
			role == 0 ? sharedSamplerOf(context, material) : context.standIns.sampler;
	}
}

function sharedSamplerOf(context: DrawContext, material: Material): SamplerId {
	for (let role = 1; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (samplerSlotOf(role) < 0 && texture.isTexture()) {
			return context.textures[texture.index].sampler;
		}
	}
	return context.standIns.sampler;
}

function bindAppTextures(context: DrawContext, material: Material, program: int32): void {
	const family = familyOf(material.appFamily);
	const views: Vec<int32> = family.viewsIn(program);
	const samplers: Vec<int32> = family.samplersIn(program);
	for (let k = 0; k < (views.length as int32); k++) {
		if (views[k] < 0) { continue; }
		context.bindings[GPU3D_BINDING_VIEW + views[k]] =
			context.viewAt(material.appTextures[k].index);
	}
	for (let k = 0; k < (samplers.length as int32); k++) {
		if (samplers[k] < 0) { continue; }
		context.bindings[GPU3D_BINDING_SAMPLER + samplers[k]] =
			context.textures[material.appTextures[k].index].sampler;
	}
}

// The view and sampler a context texture binds at, for a slot past a material's (the cookie's).
export function viewOf(this context: DrawContext, id: TextureId): ImageViewId {
	return context.viewAt(id.index);
}

export function samplerOf(this context: DrawContext, id: TextureId): SamplerId {
	return context.textures[id.index].sampler;
}

// viewAt and textureReady read `owner.view` because `asView` stops on a stale texture.
function viewAt(this context: DrawContext, index: int32): ImageViewId {
	const target: RenderTarget | null = context.textureTargets[index];
	if (target !== null) { return target.asTexture(); }
	const owner: Texture | null = context.textures[index].texture;
	if (owner === null) { return NO_VIEW; }
	owner.markSeen();
	return owner.view;
}

function stopOnFeedbackTarget(index: int32): void {
	stop(`drawItem samples texture ${index} from the render target this pass ` +
		"draws into; end the pass that writes it first");
}

function stopOnClosedTargetTexture(index: int32): void {
	stop(`drawItem samples texture ${index}, a render target that was ` +
		"closed; release the materials that sample it first");
}

export function textureReady(this context: DrawContext, index: int32): boolean {
	const target: RenderTarget | null = context.textureTargets[index];
	if (target === null) {
		const owner: Texture | null = context.textures[index].texture;
		return owner !== null && owner.view != NO_VIEW && owner.generation == contextGeneration() &&
			context.textures[index].sampler != NO_SAMPLER;
	}
	if (target.isClosed()) { stopOnClosedTargetTexture(index); }
	const generation: int32 = contextGeneration();
	if (target.image == NO_IMAGE || target.generation != generation ||
		context.textures[index].samplerGeneration != generation) {
		return false;
	}
	if (target.isAttachedToOpenPass()) { stopOnFeedbackTarget(index); }
	return true;
}
