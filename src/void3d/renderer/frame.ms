import { Program, ProgramKey, forFrameLights, storesMorphs } from "../gpu3d";
import { drawPendingMips } from "../mipGeneration";
import { Mat4 } from "../../math/math3d";
import { contextGeneration } from "../../gpu/door";
import { Environment, compute, isCurrent } from "../environment";
import {
	DrawContext,
	DrawItem,
	buryDoomed,
	rebuildMeshes,
	rebuildTextures,
	makeTextureStandIns,
	takeArrivedImages,
	uploadDirtyMeshes,
	writeUniforms,
	hasMesh,
	hasNothingToDraw,
} from "../draw";
import { UniformError } from "../uniformPool";
import {
	PassList,
	collectVisible,
	collectVisibleCulled,
	sortBackToFront,
	sortByLayer,
	sortByMaterial,
	sortByBins,
} from "../passList";
import { makeScreenTriangle } from "../screenFx";
import { Frustum3D } from "../frustum";
import { ItemCulls } from "../itemCull";
import { uploadResidentRows } from "../residentRows";
import { uploadSkinJoints } from "../skinJoints";
import { uploadMorphs } from "../morphStore";
import { Feature, hasFeature } from "../../gpu/feature";
import {
	STEP_CHECK_ITEMS,
	STEP_FRAME_BLOCKS,
	STEP_COLLECT,
	STEP_SORT_OPAQUE,
	STEP_SORT_OTHERS,
	stepClock,
	endStep,
} from "../frameSteps";
import { CAMERA_NEAR, CameraView } from "../camera";
import { ClusterAssignment } from "../clusters";
import { ClusterFrameError, assignFrame, holdsShapedLight, uploadFrame } from "../clusterFrame";
import { RendererError, meshError } from "./errors";
import { Renderer, stopOnClosed } from "./state";
import { requireOpenShadows } from "./shadows";
import { ItemsChecked, checkItems, castersRefusal } from "./itemChecks";
import { viewMatches, LightsAsked, checkLights } from "./lightChecks";
import { writeLightValues, writeFrameBlocks } from "./frameBlocks";
import { makeStandIns } from "./standIns";

function keepDrawn(renderer: Renderer, recordMaps: boolean, shaped: boolean): void {
	const context: DrawContext = renderer.context;
	while ((renderer.drawn.length as int32) < (renderer.pairs.length as int32)) {
		renderer.drawn.push(ProgramKey.of(Program.Lit));
	}
	for (let i = 0; i < (renderer.pairs.length as int32); i++) {
		const key: ProgramKey = renderer.pairs[i];
		const family: boolean = context.materials[i].appFamily != 0;
		renderer.drawn[i] = family ? key : forFrameLights(key, recordMaps, shaped);
	}
}

function adoptContext(renderer: Renderer): void {
	const context: DrawContext = renderer.context;
	const generation: int32 = contextGeneration();
	const _buried: int32 = buryDoomed(context, generation);
	takeArrivedImages(context);
	if (generation != renderer.generation) {
		rebuildMeshes(context);
		rebuildTextures(context);
		makeTextureStandIns(context);
		context.meshes[renderer.screenMesh.index].vertexBuffer = makeScreenTriangle();
		makeStandIns(renderer);
		renderer.generation = generation;
		renderer.adoptPending = true;
		renderer.changed = true;
	}
}

function writeCamera(
	renderer: Renderer, camera: Readonly<Span<float32>>,
): Result<int32, UniformError> {
	for (let i = 0; i < camera.length; i++) { renderer.cameraValues[i] = camera[i]; }
	renderer.cameraValues[CAMERA_NEAR] = renderer.reversedDepth ? -1.0 : 0.0;
	if (renderer.reversedDepth) {
		viewProjOf(camera).withReversedDepth().writeTo(renderer.cameraValues, 0);
	}
	return writeUniforms(renderer.context, renderer.cameraBlock, renderer.cameraValues);
}

function viewProjOf(camera: Readonly<Span<float32>>): Mat4 {
	return {
		m11: camera[0], m12: camera[1], m13: camera[2], m14: camera[3],
		m21: camera[4], m22: camera[5], m23: camera[6], m24: camera[7],
		m31: camera[8], m32: camera[9], m33: camera[10], m34: camera[11],
		m41: camera[12], m42: camera[13], m43: camera[14], m44: camera[15],
	};
}

function collectItems(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	frustum: Frustum3D,
	culls: ItemCulls | null,
): int32 {
	const context: DrawContext = renderer.context;
	if (culls === null) {
		return collectVisible(
			renderer.opaque, renderer.alpha, renderer.additive, renderer.decal,
			renderer.decalAfterToneMap, renderer.beforeToneMap, renderer.afterToneMap,
			renderer.overlay,
			items, context.materials, context.meshData, frustum,
		);
	}
	return collectVisibleCulled(
		renderer.opaque, renderer.alpha, renderer.additive, renderer.decal,
		renderer.decalAfterToneMap, renderer.beforeToneMap, renderer.afterToneMap, renderer.overlay,
		items, context.materials, context.meshData, frustum, culls, renderer.cullTrusted,
	);
}

function drawsSoft(renderer: Renderer, list: PassList, items: Readonly<Span<DrawItem>>): boolean {
	for (let i = 0; i < list.count; i++) {
		const item: Borrow<DrawItem> = items[list.indices[i]];
		if (renderer.drawn[item.material.index].program == Program.SoftParticle &&
			!renderer.context.meshes[item.mesh.index].hasNothingToDraw()) {
			return true;
		}
	}
	return false;
}

function sortOpaque(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	culls: ItemCulls | null,
): void {
	const context: DrawContext = renderer.context;
	if (culls === null) {
		sortByMaterial(renderer.opaque, items, renderer.drawn, context.materials);
	} else {
		sortByBins(renderer.opaque, renderer.opaqueBins, culls, renderer.drawn, context.materials);
	}
}

function sortOthers(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
): void {
	const context: DrawContext = renderer.context;
	sortBackToFront(renderer.alpha, items, camera);
	sortByLayer(renderer.additive);
	sortByLayer(renderer.decal);
	sortByLayer(renderer.decalAfterToneMap);
	sortByMaterial(renderer.beforeToneMap, items, renderer.drawn, context.materials);
	sortByMaterial(renderer.afterToneMap, items, renderer.drawn, context.materials);
	sortByMaterial(renderer.overlay, items, renderer.drawn, context.materials);
}

// Starts a frame: uploads the camera and lights, adopts a new GPU context if there is one and fills
// the pass lists from `items`. A camera or light span that is not its block's length, an item whose
// material names a program this renderer does not draw, a material whose block is not the one that
// program reads or has been released, or that lacks a texture or sampler it samples, names a
// texture it does not sample or another than it was added with, or a mesh whose vertex layout it
// does not read, or a quad-layout mesh with a vertex buffer or with instances and no instance
// buffer, or a Decal-phase item under the pixel-art preset, is refused before anything changes.
// Answers true when the context is new: every handle the caller made before is stale then (it may
// name an object of the new context), so the caller drops its own without destroying them and makes
// them again before drawing. The core has already dropped the pipelines, remade the screen
// triangle, and remade every mesh and texture that carries its CPU data (draw.ms rebuildMeshes,
// rebuildTextures); what is left is whatever the caller uploaded from buffers only it keeps.
// A frame refused after the switch answers true on the next one accepted.
export function beginFrame(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	culls: ItemCulls | null = null,
): Result<boolean, RendererError> {
	if (renderer.closed) { stopOnClosed("beginFrame"); }
	const context: DrawContext = renderer.context;
	if (!context.hasMesh(renderer.screenMesh)) {
		return Result.err(meshError(context, renderer.screenMesh));
	}
	requireOpenShadows(renderer, "beginFrame");
	let stepStart: float64 = stepClock();
	const checked: ItemsChecked = try checkItems(renderer, items, culls);
	stepStart = endStep(STEP_CHECK_ITEMS, stepStart);
	const uncast: RendererError | null = castersRefusal(renderer, items);
	if (uncast !== null) { return Result.err(uncast); }
	if ((camera.length as int32) != renderer.cameraBlock.length) {
		return Result.err(RendererError.CameraBlockLength);
	}
	if (renderer.fog !== null && renderer.cameraPosition === null) {
		return Result.err(RendererError.CameraPosition);
	}
	const asked: LightsAsked = try checkLights(renderer, lights);
	const view: CameraView | null = renderer.cameraView;
	if (asked.records > 0 || renderer.occluded || renderer.reflected) {
		if (view === null) { return Result.err(RendererError.ClusterViewUnset); }
		if (!viewMatches(view, camera)) { return Result.err(RendererError.ClusterViewStale); }
	}
	const cameraWritten: Result<int32, UniformError> = writeCamera(renderer, camera);
	if (!cameraWritten.ok) { return Result.err(RendererError.CameraBlockLength); }
	writeLightValues(renderer, lights, asked.cookie);
	const assigned: Result<ClusterAssignment, ClusterFrameError> = renderer.clusters.assignFrame(
		lights, view, renderer.lightValues);
	if (!assigned.ok) { return Result.err(RendererError.ClusterAssign); }
	const lightsWritten: Result<int32, UniformError> =
		writeUniforms(context, renderer.lightBlock, renderer.lightValues);
	if (!lightsWritten.ok) { return Result.err(RendererError.LightBlockLength); }
	writeFrameBlocks(renderer);
	keepDrawn(renderer, asked.recordMaps, holdsShapedLight(lights));
	renderer.readsTime = checked.readsTime;
	adoptContext(renderer);
	drawPendingMips(context);
	if (!uploadDirtyMeshes(context).ok) { return Result.err(RendererError.MeshWrite); }
	if (hasFeature(Feature.VertexStorage)) {
		const _joints: int64 = uploadSkinJoints(context.joints);
	}
	if (storesMorphs()) { const _morphs: int64 = uploadMorphs(context.morphs); }
	if (!renderer.clusters.uploadFrame(lights, assigned.value).ok) {
		return Result.err(RendererError.ClusterUpload);
	}
	const fresh: boolean = renderer.adoptPending;
	renderer.adoptPending = false;
	const environment: Environment | null = renderer.environment;
	if (environment !== null && !environment.isCurrent()) { environment.compute(); }
	const frustum: Frustum3D = Frustum3D.fromMatrix(viewProjOf(camera));
	stepStart = endStep(STEP_FRAME_BLOCKS, stepStart);
	renderer.culledCount = collectItems(renderer, items, frustum, culls);
	stepStart = endStep(STEP_COLLECT, stepStart);
	renderer.softParticles = checked.softParticles &&
		(drawsSoft(renderer, renderer.alpha, items) ||
			drawsSoft(renderer, renderer.additive, items));
	renderer.frameCulls = culls;
	if (culls !== null && hasFeature(Feature.VertexStorage)) {
		const _uploaded: int64 = uploadResidentRows(renderer.resident, culls);
	}
	sortOpaque(renderer, items, culls);
	stepStart = endStep(STEP_SORT_OPAQUE, stepStart);
	sortOthers(renderer, items, camera);
	const _sorted: float64 = endStep(STEP_SORT_OTHERS, stepStart);
	return Result.ok(fresh);
}
