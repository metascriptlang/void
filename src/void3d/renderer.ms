// Port of h3d.scene.Renderer: what every renderer does, and no look of its own.
//
// Heaps' base Renderer walks nothing and draws nothing (render() is abstract); it owns the
// named PassLists, sorts them and gives subclasses setTarget/copy. Here the same core owns the
// pass lists (Opaque, Alpha back to front, Additive), the scene's camera and light uniform
// blocks, the frame's time (RenderContext.time, the `global.time` shaders read), the screen
// triangle every ScreenFx draws, and the GPU context bookkeeping. A preset
// (pixelArtRenderer.ms, as fwd.Renderer / pbr.Renderer are in Heaps) owns targets and passes
// and calls beginFrame, drawPassLists (or drawPhase, one list at a time, as Heaps'
// renderPass) and drawScreen in its own order, between openPrepare,
// closePrepare and openScreen, which hold its two halves to one sokol frame.
//
// It takes a Span<DrawItem> and the camera block, never a scene (docs/VOID3D.md, Porting
// rules); the items' meshes and materials live in the DrawContext it was made on. It draws each
// material's program key in its preset: the core's, or the one a preset makes it with.

import {
	Program,
	ProgramKey,
	Preset,
	ProgramError,
	VERTEX_UNIFORM_SLOT,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_SLOT,
	LIGHT_UNIFORM_LENGTH,
	LIGHT_RECORD_LENGTH,
	LIGHT_RECORD_SHAPE,
	LIGHT_COOKIE,
	LIGHT_COOKIE_MATRIX,
	LIGHT_KIND_SPOT,
	FRAME_UNIFORM_SLOT,
	FRAME_UNIFORM_LENGTH,
	FRAME_TIME,
	FRAME_EXPOSURE,
	FRAME_LINEAR,
	FRAME_TONE_MODE,
	FRAME_CAMERA_POSITION,
	FRAME_OCCLUDED,
	FRAME_ENV_POWER,
	FRAME_ENV_LEVELS,
	FRAME_ENV_COS,
	FRAME_ENV_SIN,
	destroyBuffer,
	forFrameLights,
	storesMorphs,
} from "./gpu3d";
import { Phase, isTonePhase, UniformBlock } from "./material";
import { TextureId, NO_TEXTURE } from "./texture";
import { drawPendingMips } from "./mipGeneration";
import { Vec3, Mat4 } from "../math/math3d";
import {
	PassState,
	passState,
	contextGeneration,
	makeCubeImage,
	makeImage,
	makeTextureView,
	makeSampler,
	destroyImage,
	destroyView,
	destroySampler,
} from "../gpu/door";
import { FilterMode, Wrap } from "../gpu/state";
import { Environment, compute, isCurrent, specLevels } from "./environment";
import {
	DrawContext,
	DrawItem,
	MeshId,
	MaterialId,
	NO_MESH,
	NO_MATERIAL,
	MeshUploadError,
	addMesh,
	releaseMesh,
	HandleError,
	buryDoomed,
	rebuildMeshes,
	rebuildTextures,
	makeTextureStandIns,
	takeArrivedImages,
	uploadDirtyMeshes,
	reserveUniforms,
	writeUniforms,
	validSkin,
	validRange,
} from "./draw";
import { UniformError, ownRange, disownRange } from "./uniformPool";
import {
	PassList,
	collectVisible,
	collectVisibleCulled,
	sortBackToFront,
	sortByLayer,
	sortByMaterial,
	sortByBins,
} from "./passList";
import { screenMesh, makeScreenTriangle } from "./screenFx";
import { Frustum3D } from "./frustum";
import { ItemCulls } from "./itemCull";
import { ResidentRows, releaseResidentRows, uploadResidentRows } from "./residentRows";
import { uploadSkinJoints } from "./skinJoints";
import { uploadMorphs } from "./morphStore";
import { Feature, hasFeature } from "../gpu/feature";
import {
	STEP_CHECK_ITEMS,
	STEP_FRAME_BLOCKS,
	STEP_COLLECT,
	STEP_SORT_OPAQUE,
	STEP_SORT_OTHERS,
	stepClock,
	endStep,
} from "./frameSteps";
import { DirShadowMap, castsAll } from "./dirShadowMap";
import {
	SpotShadowError,
	NOT_A_RECORD,
	spotCasters,
	spotShadowView,
	casterRecord,
	recordKind,
} from "./spotShadow";
import { CubeShadowError, cubeCasters, cubeShadowViews } from "./cubeShadow";
import { CameraView } from "./camera";
import { ClusterAssignment, ClusterConfig } from "./clusters";
import {
	ClusterFrame,
	ClusterFrameError,
	assignFrame,
	closeClusterFrame,
	holdsShapedLight,
	recordCountOf,
	uploadFrame,
} from "./clusterFrame";
import { writeFog } from "./fog";
import { RendererError, meshError, castError } from "./renderer/errors";
import { ToneMode, Renderer, stopOnClosed } from "./renderer/state";
import { stopOnClosedShadow } from "./renderer/shadows";
import { pairProgram, readsFrameTime } from "./renderer/itemChecks";

export { RendererError, castError } from "./renderer/errors";
export { ToneMode, Renderer, sceneDepthFormat, isClosed } from "./renderer/state";
export {
	attachEnvironment,
	setElapsedTime,
	setTimeWrap,
	setToneMode,
	setExposure,
	setFog,
	setCameraPosition,
	setCameraView,
} from "./renderer/settings";
export {
	markChanged,
	needsFrame,
	openPrepare,
	closePrepare,
	keepPrepared,
	openScreen,
	releasePrepared,
} from "./renderer/prepared";
export { pickMeshLods } from "./renderer/meshLods";
export {
	attachShadow,
	attachSpotShadow,
	attachCubeShadow,
	drawShadowPass,
} from "./renderer/shadows";
export {
	drawPassLists,
	drawPhase,
	drawDecals,
	phaseCount,
	phaseReads,
	drawScreen,
} from "./renderer/passes";
export { fadesWithDistance, readsFrameTime } from "./renderer/itemChecks";

// Floats of the uniform pool the core reserves: camera, lights, the frame block and the late one.
export const RENDERER_UNIFORM_LENGTH: int32 =
	VERTEX_UNIFORM_LENGTH + LIGHT_UNIFORM_LENGTH + FRAME_UNIFORM_LENGTH + FRAME_UNIFORM_LENGTH;

// createDrawing checked that the pool fits the block, and the renderer owns it, so nothing but
// the renderer can release it.
function reserveOwned(context: DrawContext, slot: int32, length: int32): UniformBlock {
	const reserved: Result<UniformBlock, UniformError> = reserveUniforms(context, slot, length);
	if (!reserved.ok) { unreachable; }
	if (!ownRange(context.uniforms, reserved.value).ok) { unreachable; }
	return reserved.value;
}

// Reserves the camera, light and frame blocks and adds the screen triangle's mesh to `context`. No
// GPU object is made here: the first beginFrame makes them. It draws the core's programs.
export function create(
	this typeof Renderer,
	context: DrawContext,
): Result<Renderer, RendererError> {
	return Renderer.createDrawing(context, Preset.Core);
}

// The same, drawing its materials' programs in `preset`: a preset's.
export function createDrawing(
	this typeof Renderer,
	context: DrawContext,
	preset: Preset,
): Result<Renderer, RendererError> {
	context.requireOpen("Renderer.createDrawing");
	const blocks: Vec<int32> =
		[VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, FRAME_UNIFORM_LENGTH, FRAME_UNIFORM_LENGTH];
	if (!context.uniforms.fits(blocks).ok) {
		return Result.err(RendererError.UniformPoolFull);
	}
	const cameraBlock: UniformBlock =
		reserveOwned(context, VERTEX_UNIFORM_SLOT, VERTEX_UNIFORM_LENGTH);
	const lightBlock: UniformBlock =
		reserveOwned(context, LIGHT_UNIFORM_SLOT, LIGHT_UNIFORM_LENGTH);
	const frameBlock: UniformBlock =
		reserveOwned(context, FRAME_UNIFORM_SLOT, FRAME_UNIFORM_LENGTH);
	const lateFrameBlock: UniformBlock =
		reserveOwned(context, FRAME_UNIFORM_SLOT, FRAME_UNIFORM_LENGTH);
	const screen: Result<MeshId, MeshUploadError> = addMesh(context, screenMesh(0));
	if (!screen.ok) { unreachable; }
	return Result.ok({
		context: context,
		opaque: PassList.forPhase(Phase.Opaque),
		opaqueBins: PassList.forPhase(Phase.Opaque),
		alpha: PassList.forPhase(Phase.Alpha),
		additive: PassList.forPhase(Phase.Additive),
		decal: PassList.forPhase(Phase.Decal),
		decalAfterToneMap: PassList.forPhase(Phase.DecalAfterToneMap),
		beforeToneMap: PassList.forPhase(Phase.BeforeToneMap),
		afterToneMap: PassList.forPhase(Phase.AfterToneMap),
		overlay: PassList.forPhase(Phase.Overlay),
		softParticles: false,
		cameraBlock: cameraBlock,
		lightBlock: lightBlock,
		frameBlock: frameBlock,
		sceneGlobals: [cameraBlock, lightBlock, frameBlock],
		lateFrameBlock: lateFrameBlock,
		lateGlobals: [cameraBlock, lightBlock, lateFrameBlock],
		lateFrameValues: new Array(FRAME_UNIFORM_LENGTH),
		time: 0.0,
		elapsedTime: 0.0,
		timeWrap: 0.0,
		exposure: 0.0,
		toneMode: ToneMode.Linear,
		fog: null,
		linearOutput: false,
		normalMrt: false,
		frameValues: new Array(FRAME_UNIFORM_LENGTH),
		cameraPosition: null,
		cameraView: null,
		occluded: false,
		occlusion: 0,
		clusters: ClusterFrame.create(ClusterConfig.defaults()),
		lightValues: new Array(LIGHT_UNIFORM_LENGTH),
		cookie: NO_TEXTURE,
		readsTime: false,
		preset: preset,
		drawn: [],
		cullTrusted: [],
		frameCulls: null,
		resident: ResidentRows.empty(),
		pairs: [],
		shadow: null,
		spotShadow: null,
		cubeShadow: null,
		depthStencil: false,
		environment: null,
		blackCube: 0,
		blackCubeView: 0,
		blackCubeSampler: 0,
		clearTexel: 0,
		clearTexelView: 0,
		screenMesh: screen.value,
		generation: 0,
		adoptPending: false,
		changed: true,
		prepared: false,
		preparedFrame: 0,
		kept: false,
		culledCount: 0,
		meshLodScale: 1.0,
		closed: false,
	});
}

function stopOnCullRows(rows: int32, items: int32): void {
	console.log(`void3d: beginFrame got ${rows} cull rows for ${items} ` +
		"items; the rows describe the items their owner's refresh wrote");
	unreachable;
}

function makeStandIns(renderer: Renderer): void {
	const black: uint32[] = [0, 0, 0, 0, 0, 0];
	renderer.blackCube = makeCubeImage(black, 1);
	renderer.blackCubeView = makeTextureView(renderer.blackCube);
	renderer.blackCubeSampler = makeSampler(FilterMode.Linear, Wrap.Clamp);
	if (renderer.blackCube == 0 || renderer.blackCubeView == 0 || renderer.blackCubeSampler == 0) {
		console.log(
			"void3d: the GPU refused the 1x1 black cube a pbr key reads without an environment",
		);
		unreachable;
	}
	const clear: uint32[] = [0];
	renderer.clearTexel = makeImage(clear, 1, 1);
	renderer.clearTexelView = makeTextureView(renderer.clearTexel);
	if (renderer.clearTexel == 0 || renderer.clearTexelView == 0) {
		console.log("void3d: the GPU refused the 1x1 clear texel a lit key reads without a cookie");
		unreachable;
	}
}

// pbr/SpotLight.hx generateLightProj and Light.hx screenToUv (157): the cookie spot's camera,
// which is the spot map's (spotShadowView), then NDC to the texture's uv, row 0 at the top as
// an uploaded image's is on every backend.
export function cookieMapOf(view: CameraView): Mat4 {
	const uv: Mat4 = {
		m11: 0.5, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: -0.5, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: 0.5, m42: 0.5, m43: 0.0, m44: 1.0,
	};
	return view.viewProj * uv;
}

function writeEnvironment(renderer: Renderer): void {
	const environment: Environment | null = renderer.environment;
	if (environment === null) {
		renderer.frameValues[FRAME_ENV_POWER] = 0.0;
		renderer.frameValues[FRAME_ENV_LEVELS] = 0.0;
		renderer.frameValues[FRAME_ENV_COS] = 1.0;
		renderer.frameValues[FRAME_ENV_SIN] = 0.0;
		return;
	}
	renderer.frameValues[FRAME_ENV_POWER] = environment.power * environment.power;
	renderer.frameValues[FRAME_ENV_LEVELS] = environment.specLevels() as float32;
	renderer.frameValues[FRAME_ENV_COS] = Math.cos(environment.rotation as float64) as float32;
	renderer.frameValues[FRAME_ENV_SIN] = Math.sin(environment.rotation as float64) as float32;
}

// h3d.shader.pbr.ToneMapping.set_exposure: exposureExp = Math.exp(exposure).
export function exposureMultiplier(stops: float32): float32 {
	return Math.exp(stops) as float32;
}

function viewMatches(view: CameraView, camera: Readonly<Span<float32>>): boolean {
	const m: Mat4 = view.viewProj;
	const values: Vec<float32> = [
		m.m11, m.m12, m.m13, m.m14, m.m21, m.m22, m.m23, m.m24,
		m.m31, m.m32, m.m33, m.m34, m.m41, m.m42, m.m43, m.m44,
	];
	for (let i = 0; i < 16; i++) {
		if (values[i] != camera[i]) { return false; }
	}
	return true;
}

export function frameTime(time: float64, wrap: float64): float32 {
	if (wrap <= 0.0) { return time as float32; }
	return (time - Math.floor(time / wrap) * wrap) as float32;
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
	const shadow: DirShadowMap | null = renderer.shadow;
	const spotShadow: DirShadowMap | null = renderer.spotShadow;
	const cubeShadow: DirShadowMap | null = renderer.cubeShadow;
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("beginFrame"); }
	if (spotShadow !== null && spotShadow.isClosed()) { stopOnClosedShadow("beginFrame"); }
	if (cubeShadow !== null && cubeShadow.isClosed()) { stopOnClosedShadow("beginFrame"); }
	const shadowed: boolean = shadow !== null || spotShadow !== null || cubeShadow !== null;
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
	let stepStart: float64 = stepClock();
	const byPair: boolean = culls !== null && culls.itemChecks == 0;
	if (culls !== null && byPair) {
		for (let p = 0; p < (culls.pairs.length as int32); p++) {
			if (culls.pairs[p].rows == 0) { continue; }
			const mesh: MeshId = culls.pairs[p].mesh;
			const material: MaterialId = culls.pairs[p].material;
			if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
			const pair: Result<ProgramKey, RendererError> =
				pairProgram(renderer, mesh, material, shadowed);
			if (!pair.ok) { return Result.err(pair.error); }
			renderer.pairs[material.index] = pair.value;
			readsTime = readsTime || readsFrameTime(context, material.index, pair.value);
			const phase: Phase = context.materials[material.index].phase;
			decal = decal || phase == Phase.Decal;
			decalAfterToneMap = decalAfterToneMap || phase == Phase.DecalAfterToneMap;
			tonePhase = tonePhase || isTonePhase(phase);
			soft = soft || pair.value.program == Program.SoftParticle;
			if (pair.value.skinned) { return Result.err(RendererError.SkinPose); }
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
			const pair: Result<ProgramKey, RendererError> =
				pairProgram(renderer, mesh, material, shadowed);
			if (!pair.ok) { return Result.err(pair.error); }
			checked = pair.value;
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
	stepStart = endStep(STEP_CHECK_ITEMS, stepStart);
	if ((decal || decalAfterToneMap) && renderer.preset == Preset.PixelArt) {
		return Result.err(RendererError.DecalPreset);
	}
	if (tonePhase && renderer.preset == Preset.PixelArt) {
		return Result.err(RendererError.TonePhasePreset);
	}
	if (shadow !== null) {
		const cast: Result<int32, ProgramError> = shadow.castsAll(items);
		if (!cast.ok) { return Result.err(castError(cast.error)); }
	}
	if (spotShadow !== null) {
		const cast: Result<int32, ProgramError> = spotShadow.castsAll(items);
		if (!cast.ok) { return Result.err(castError(cast.error)); }
	}
	if (cubeShadow !== null) {
		const cast: Result<int32, ProgramError> = cubeShadow.castsAll(items);
		if (!cast.ok) { return Result.err(castError(cast.error)); }
	}
	if ((camera.length as int32) != renderer.cameraBlock.length) {
		return Result.err(RendererError.CameraBlockLength);
	}
	if (renderer.fog !== null && renderer.cameraPosition === null) {
		return Result.err(RendererError.CameraPosition);
	}
	const counted: Result<int32, ClusterFrameError> = recordCountOf(lights);
	if (!counted.ok) { return Result.err(RendererError.LightBlockLength); }
	const records: int32 = counted.value;
	if (renderer.preset == Preset.PixelArt) {
		for (let i = 0; i < records; i++) {
			const record: int32 = LIGHT_UNIFORM_LENGTH + i * LIGHT_RECORD_LENGTH;
			const kind: int32 = record + LIGHT_RECORD_SHAPE + 3;
			if (lights[kind] != 0.0) { return Result.err(RendererError.ShapedLightPreset); }
		}
	}
	const spotCast: Result<Vec<int32>, SpotShadowError> = spotCasters(lights);
	if (!spotCast.ok) { return Result.err(RendererError.BadShadowSpot); }
	const spotsShadowed: boolean = spotCast.value.length > 0;
	for (const light of spotCast.value) {
		if (!spotShadowView(lights, light).ok) { return Result.err(RendererError.BadShadowSpot); }
	}
	if (spotsShadowed && spotShadow === null) {
		return Result.err(RendererError.SpotShadowUnattached);
	}
	const cubeCast: Result<Vec<int32>, CubeShadowError> = cubeCasters(lights);
	if (!cubeCast.ok) { return Result.err(RendererError.BadCubeShadow); }
	const cubesShadowed: boolean = cubeCast.value.length > 0;
	for (const light of cubeCast.value) {
		if (!cubeShadowViews(lights, light).ok) { return Result.err(RendererError.BadCubeShadow); }
	}
	if (cubesShadowed && cubeShadow === null) {
		return Result.err(RendererError.CubeShadowUnattached);
	}
	const cookieSpot: int32 = casterRecord(lights, LIGHT_COOKIE);
	if (cookieSpot == NOT_A_RECORD ||
		(cookieSpot >= 0 && recordKind(lights, cookieSpot) != LIGHT_KIND_SPOT)) {
		return Result.err(RendererError.BadCookieSpot);
	}
	let cookie: TextureId = NO_TEXTURE;
	let cookieMatrix: Mat4 | null = null;
	if (cookieSpot >= 0) {
		const placed: Result<CameraView, SpotShadowError> = spotShadowView(lights, cookieSpot);
		if (!placed.ok) { return Result.err(RendererError.BadCookieSpot); }
		cookieMatrix = cookieMapOf(placed.value);
		cookie = {
			store: lights[LIGHT_COOKIE + 1] as int32,
			index: lights[LIGHT_COOKIE + 2] as int32,
			generation: lights[LIGHT_COOKIE + 3] as int32,
		};
		if (!context.hasTexture(cookie)) { return Result.err(RendererError.StaleCookie); }
	}
	const view: CameraView | null = renderer.cameraView;
	const viewed: boolean = records > 0 || renderer.occluded;
	if (viewed && view === null) { return Result.err(RendererError.ClusterViewUnset); }
	if (viewed && view !== null && !viewMatches(view, camera)) {
		return Result.err(RendererError.ClusterViewStale);
	}
	const cameraWritten: Result<int32, UniformError> =
		writeUniforms(context, renderer.cameraBlock, camera);
	if (!cameraWritten.ok) { return Result.err(RendererError.CameraBlockLength); }
	for (let i = 0; i < LIGHT_UNIFORM_LENGTH; i++) { renderer.lightValues[i] = lights[i]; }
	const matrixPart: Span<float32> =
		renderer.lightValues[LIGHT_COOKIE_MATRIX..LIGHT_COOKIE_MATRIX + 16];
	if (cookieMatrix !== null) {
		cookieMatrix.writeTo(matrixPart, 0);
	} else {
		for (let i = 0; i < 16; i++) { matrixPart[i] = 0.0; }
	}
	renderer.cookie = cookie;
	const assigned: Result<ClusterAssignment, ClusterFrameError> = renderer.clusters.assignFrame(
		lights, view, renderer.lightValues);
	if (!assigned.ok) { return Result.err(RendererError.ClusterAssign); }
	const lightsWritten: Result<int32, UniformError> =
		writeUniforms(context, renderer.lightBlock, renderer.lightValues);
	if (!lightsWritten.ok) { return Result.err(RendererError.LightBlockLength); }
	renderer.time = renderer.time + renderer.elapsedTime;
	renderer.frameValues[FRAME_TIME] = frameTime(renderer.time, renderer.timeWrap);
	renderer.frameValues[FRAME_EXPOSURE] = exposureMultiplier(renderer.exposure);
	renderer.frameValues[FRAME_LINEAR] = renderer.linearOutput ? 1.0 : 0.0;
	renderer.frameValues[FRAME_TONE_MODE] = renderer.toneMode as float32;
	renderer.frameValues[FRAME_OCCLUDED] = renderer.occluded ? 1.0 : 0.0;
	const eye: Vec3 | null = renderer.cameraPosition;
	if (eye !== null) {
		renderer.frameValues[FRAME_CAMERA_POSITION] = eye.x;
		renderer.frameValues[FRAME_CAMERA_POSITION + 1] = eye.y;
		renderer.frameValues[FRAME_CAMERA_POSITION + 2] = eye.z;
	}
	writeEnvironment(renderer);
	writeFog(renderer.frameValues, renderer.fog, exposureMultiplier(renderer.exposure));
	if (!writeUniforms(context, renderer.frameBlock, renderer.frameValues).ok) { unreachable; }
	for (let i = 0; i < FRAME_UNIFORM_LENGTH; i++) {
		renderer.lateFrameValues[i] = renderer.frameValues[i];
	}
	writeFog(renderer.lateFrameValues, null, 1.0);
	renderer.lateFrameValues[FRAME_OCCLUDED] = 0.0;
	renderer.lateFrameValues[FRAME_EXPOSURE] = 1.0;
	renderer.lateFrameValues[FRAME_LINEAR] = 0.0;
	renderer.lateFrameValues[FRAME_TONE_MODE] = ToneMode.Linear as float32;
	if (!writeUniforms(context, renderer.lateFrameBlock, renderer.lateFrameValues).ok) {
		unreachable;
	}
	while ((renderer.drawn.length as int32) < (renderer.pairs.length as int32)) {
		renderer.drawn.push(ProgramKey.of(Program.Lit));
	}
	const recordMaps: boolean = spotsShadowed || cubesShadowed || cookieSpot >= 0;
	const shaped: boolean = holdsShapedLight(lights);
	for (let i = 0; i < (renderer.pairs.length as int32); i++) {
		const key: ProgramKey = renderer.pairs[i];
		const family: boolean = context.materials[i].appFamily != 0;
		renderer.drawn[i] = family ? key : forFrameLights(key, recordMaps, shaped);
	}
	renderer.readsTime = readsTime;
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
	let viewProj: Mat4 = {
		m11: camera[0], m12: camera[1], m13: camera[2], m14: camera[3],
		m21: camera[4], m22: camera[5], m23: camera[6], m24: camera[7],
		m31: camera[8], m32: camera[9], m33: camera[10], m34: camera[11],
		m41: camera[12], m42: camera[13], m43: camera[14], m44: camera[15],
	};
	let frustum: Frustum3D = Frustum3D.fromMatrix(viewProj);
	stepStart = endStep(STEP_FRAME_BLOCKS, stepStart);
	renderer.culledCount = culls === null ? collectVisible(
		renderer.opaque, renderer.alpha, renderer.additive, renderer.decal,
		renderer.decalAfterToneMap, renderer.beforeToneMap, renderer.afterToneMap, renderer.overlay,
		items, context.materials, context.meshData, frustum,
	) : collectVisibleCulled(
		renderer.opaque, renderer.alpha, renderer.additive, renderer.decal,
		renderer.decalAfterToneMap, renderer.beforeToneMap, renderer.afterToneMap, renderer.overlay,
		items, context.materials, context.meshData, frustum, culls, renderer.cullTrusted,
	);
	stepStart = endStep(STEP_COLLECT, stepStart);
	renderer.softParticles =
		soft && (drawsSoft(renderer, renderer.alpha, items) || drawsSoft(renderer, renderer.additive, items));
	renderer.frameCulls = culls;
	if (culls !== null && hasFeature(Feature.VertexStorage)) {
		const _uploaded: int64 = uploadResidentRows(renderer.resident, culls);
	}
	if (culls === null) {
		sortByMaterial(renderer.opaque, items, renderer.drawn, context.materials);
	} else {
		sortByBins(renderer.opaque, renderer.opaqueBins, culls, renderer.drawn, context.materials);
	}
	stepStart = endStep(STEP_SORT_OPAQUE, stepStart);
	sortBackToFront(renderer.alpha, items, camera);
	sortByLayer(renderer.additive);
	sortByLayer(renderer.decal);
	sortByLayer(renderer.decalAfterToneMap);
	sortByMaterial(renderer.beforeToneMap, items, renderer.drawn, context.materials);
	sortByMaterial(renderer.afterToneMap, items, renderer.drawn, context.materials);
	sortByMaterial(renderer.overlay, items, renderer.drawn, context.materials);
	const _sorted: float64 = endStep(STEP_SORT_OTHERS, stepStart);
	return Result.ok(fresh);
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

export function closeRenderer(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("closeRenderer"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeRenderer with a pass open; endPass ends it");
		unreachable;
	}
	const context: DrawContext = renderer.context;
	if (!context.hasMesh(renderer.screenMesh)) { stopOnLostScreenMesh(context, renderer); }
	const screen: int32 = renderer.screenMesh.index;
	const buffer: uint32 = context.meshes[screen].vertexBuffer;
	if (buffer != 0 && renderer.generation == contextGeneration()) { destroyBuffer(buffer); }
	if (renderer.blackCube != 0 && renderer.generation == contextGeneration()) {
		destroyView(renderer.blackCubeView);
		destroyImage(renderer.blackCube);
		destroySampler(renderer.blackCubeSampler);
	}
	if (renderer.clearTexel != 0 && renderer.generation == contextGeneration()) {
		destroyView(renderer.clearTexelView);
		destroyImage(renderer.clearTexel);
	}
	renderer.blackCube = 0;
	renderer.blackCubeView = 0;
	renderer.blackCubeSampler = 0;
	renderer.clearTexel = 0;
	renderer.clearTexelView = 0;
	closeClusterFrame(renderer.clusters);
	releaseResidentRows(renderer.resident);
	context.meshes[screen].vertexBuffer = 0;
	const released: Result<int32, HandleError> = releaseMesh(context, renderer.screenMesh);
	if (!released.ok) { stopOnLostScreenMesh(context, renderer); }
	const camera: Result<int32, UniformError> = disownRange(context.uniforms, renderer.cameraBlock);
	const light: Result<int32, UniformError> = disownRange(context.uniforms, renderer.lightBlock);
	const frame: Result<int32, UniformError> = disownRange(context.uniforms, renderer.frameBlock);
	const late: Result<int32, UniformError> =
		disownRange(context.uniforms, renderer.lateFrameBlock);
	if (!camera.ok || !light.ok || !frame.ok || !late.ok) {
		console.log("void3d: closeRenderer found a block of its own already given back");
		unreachable;
	}
	renderer.closed = true;
}

function stopOnLostScreenMesh(context: DrawContext, renderer: Renderer): void {
	const holders: int32 = context.meshHolders[renderer.screenMesh.index];
	console.log(`void3d: closeRenderer found its screen mesh released (${holders} holders)`);
	unreachable;
}
