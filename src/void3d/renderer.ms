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
	drawnIn,
	withStoredJoints,
	VertexLayout,
	SKIN_UNIFORM_SLOT,
	vertexLayoutOf,
	drawsQuads,
	VERTEX_UNIFORM_SLOT,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_SLOT,
	LIGHT_UNIFORM_LENGTH,
	LIGHT_RECORD_LENGTH,
	LIGHT_RECORD_SHAPE,
	LIGHT_CLUSTER_GRID,
	LIGHT_COOKIE,
	LIGHT_COOKIE_MATRIX,
	LIGHT_KIND_SPOT,
	CLUSTER_SCENE_VIEWS,
	CLUSTER_SCENE_SAMPLERS,
	SHADOW_UNIFORM_SLOT,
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
	destroyBuffer,
	programRow,
	forFrameLights,
	storesMorphs,
} from "./gpu3d";
import { familyOf, programFor } from "./appMaterial";
import {
	Material,
	Phase,
	isDecalPhase,
	isLatePhase,
	isTonePhase,
	UniformBlock,
	MATERIAL_TEXTURE_ROLES,
	viewSlotOf,
	samplerSlotOf,
} from "./material";
import { TextureId, NO_TEXTURE } from "./texture";
import { drawPendingMips } from "./mipGeneration";
import { Vec3, vec3 } from "../math/math3d";
import { TargetLayout } from "../gpu/target";
import {
	PassState,
	passState,
	UNIFORM_SLOTS,
	contextGeneration,
	frameIndex,
	PixelFormat,
	makeCubeImage,
	makeImage,
	makeTextureView,
	makeSampler,
	destroyImage,
	destroyView,
	destroySampler,
	originTopLeft,
} from "../gpu/door";
import { Blend, FilterMode, Wrap } from "../gpu/state";
import { Environment, compute, isCurrent, specLevels } from "./environment";
import "../gpu/cubeTarget";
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
	imagesArrived,
	uploadDirtyMeshes,
	reserveUniforms,
	writeUniforms,
	drawItem,
	validSkin,
	validRange,
	SceneTexture,
	NO_SCENE_TEXTURE,
	slotBit,
} from "./draw";
import { UniformError, ownRange, disownRange } from "./uniformPool";
import {
	PassList, collectVisible, collectVisibleCulled, sortBackToFront, sortByLayer, sortByMaterial,
	sortByBins,
	drawPassList,
} from "./passList";
import { screenMesh, screenItem, makeScreenTriangle } from "./screenFx";
import { Mat4 } from "../math/math3d";
import { Frustum3D } from "./frustum";
import { ItemCulls } from "./itemCull";
import { ResidentRows, releaseResidentRows, uploadResidentRows } from "./residentRows";
import { uploadSkinJoints } from "./skinJoints";
import { uploadMorphs } from "./morphStore";
import { Feature, hasFeature } from "../gpu/feature";
import {
	STEP_CHECK_ITEMS, STEP_FRAME_BLOCKS, STEP_COLLECT, STEP_SORT_OPAQUE, STEP_SORT_OTHERS,
	stepClock, endStep,
} from "./frameSteps";
import {
	DirShadowMap, ShadowKind, ShadowSamplingKind, castsAll, drawShadows, carryShadows,
	sceneTexture,
} from "./dirShadowMap";
import {
	SpotShadowError, NOT_A_RECORD, spotCasters, spotShadowView, casterRecord, recordKind,
} from "./spotShadow";
import { CubeShadowError, cubeCasters, cubeShadowViews } from "./cubeShadow";
import {
	CameraView, CAMERA_EYE, CAMERA_NEAR, CAMERA_PROJECTION_X, CAMERA_PROJECTION_Y,
} from "./camera";
import { screenRatioFor, rangeFor } from "./meshLod";
import { ClusterAssignment, ClusterConfig } from "./clusters";
import {
	ClusterFrame,
	ClusterFrameError,
	assignFrame,
	closeClusterFrame,
	clusterSampler,
	clustersView,
	holdsShapedLight,
	indicesView,
	recordCountOf,
	recordsView,
	uploadFrame,
} from "./clusterFrame";
import { DistanceFog, fogRefusal, writeFog } from "./fog";

export interface Renderer {
	readonly context: DrawContext;
	opaque: PassList;
	opaqueBins: PassList;
	alpha: PassList;
	additive: PassList;
	decal: PassList;
	decalAfterToneMap: PassList;
	beforeToneMap: PassList;
	afterToneMap: PassList;
	overlay: PassList;
	// The last accepted frame draws a SoftParticle in `alpha` or `additive`, so drawPhase needs the
	// scene depth for both.
	softParticles: boolean;
	cameraBlock: UniformBlock;
	lightBlock: UniformBlock;
	frameBlock: UniformBlock;
	sceneGlobals: Vec<UniformBlock>;
	// The frame block of the passes onto the tone-mapped colour: the colour a scene program writes
	// there is encoded and unexposed (FRAME_LINEAR 0, exposure 1, the linear curve), and
	// lateGlobals is sceneGlobals with it in the frame block's place.
	lateFrameBlock: UniformBlock;
	lateGlobals: Vec<UniformBlock>;
	lateFrameValues: Vec<float32>;
	// h3d.scene.RenderContext's `time` and `elapsedTime`, in seconds and 64-bit as Haxe's Float:
	// each beginFrame adds the elapsed time to the time, then writes the time into the frame
	// block as a float32. Void keeps no clock, so the elapsed time stays 0 until the caller sets
	// it (setElapsedTime); the time is the caller's to set too.
	time: float64;
	elapsedTime: float64;
	// Bevy's `GlobalsUniform.time` wraps at an hour; Heaps' `global.time` never does, so this is 0,
	// no wrap, until setTimeWrap.
	timeWrap: float64;
	// h3d.scene.pbr.Renderer's `exposure`, in its unit: stops of e, the multiplier exp(exposure),
	// 0 exposing nothing. Its toneMode is Linear, the one curve here (docs/VOID3D.md, M45).
	exposure: float32;
	toneMode: ToneMode;
	fog: DistanceFog | null;
	// The scene passes draw into an HDR target: scene programs write linear colour, and the
	// preset that set this exposes and encodes it in its own pass.
	linearOutput: boolean;
	// Forward's enabled outline draws opaque meshes with their normal MRT variants.
	normalMrt: boolean;
	frameValues: Vec<float32>;
	// The eye a pbr key's view vector, a cube reflection and a distance fade start from
	// (setCameraPosition); a frame drawing any of them without one is refused.
	cameraPosition: Vec3 | null;
	// The view the camera block was resolved from (setCameraView), which the frame's lights are
	// clustered in; a frame with a positioned light and no view is refused.
	cameraView: CameraView | null;
	// Whether the opaque list reads `occlusion`, the view its preset drew the ambient occlusion
	// into after beginFrame; both are the preset's to set.
	occluded: boolean;
	occlusion: uint32;
	clusters: ClusterFrame;
	// The light block as written: the caller's ambient and sun, then the clusters' fields, then
	// the cookie spot's record and the matrix to its map.
	lightValues: Vec<float32>;
	// The frame's cookie texture (the light block's LIGHT_COOKIE id), NO_TEXTURE without one.
	cookie: TextureId;
	// The last frame drew a material whose UV transform scrolls.
	readsTime: boolean;
	preset: Preset;
	// Per material, the key the last accepted frame draws it with, indexed like the context's.
	drawn: Vec<ProgramKey>;
	cullTrusted: Vec<boolean>;
	frameCulls: ItemCulls | null;
	resident: ResidentRows;
	// The keys beginFrame's checks resolve, kept apart from `drawn` until the frame is accepted.
	pairs: Vec<ProgramKey>;
	shadow: DirShadowMap | null;
	spotShadow: DirShadowMap | null;
	cubeShadow: DirShadowMap | null;
	// Whether the scene depth the owning renderer allocates is DepthStencil, so a material's
	// Pass.stencil can test it.
	depthStencil: boolean;
	// h3d.scene.pbr.Renderer's `env`: the image-based light of every pbr key (attachEnvironment).
	environment: Environment | null;
	// What a pbr key reads with no environment attached, made once per GPU context.
	blackCube: uint32;
	blackCubeView: uint32;
	blackCubeSampler: uint32;
	// The cookie slot's texel when no spot has a cookie or its texture is not drawable this
	// frame: clear, so a cookie that failed to upload lights nothing, as a material draws nothing.
	clearTexel: uint32;
	clearTexelView: uint32;
	screenMesh: MeshId;
	// The GPU context the handles in play belong to; 0 before the first frame.
	generation: int32;
	// The handles beginFrame rebuilt for a new context are still to be reported as new: set when
	// it adopts one, cleared when a frame is accepted, so a refused frame loses nothing.
	adoptPending: boolean;
	// Something changed since the last frame (V6: the host skips frames that would draw the
	// same image).
	changed: boolean;
	prepared: boolean;
	preparedFrame: uint32;
	// A prepare finished, so its targets hold a frame a later screen half may draw again.
	kept: boolean;
	culledCount: int32;
	meshLodScale: float64;
	closed: boolean;
}

export enum RendererError {
	UniformPoolFull,
	CameraBlockLength,
	LightBlockLength,
	ProgramNotDrawn,
	// The material's appMaterial family names no program row for the key it is drawn with here.
	AppMaterialRow,
	MaterialBlock,
	VertexLayout,
	MaterialTexture,
	QuadMesh,
	UniformsReplaced,
	TextureReplaced,
	StaleMesh,
	StaleMaterial,
	ForeignMesh,
	ForeignMaterial,
	ProgramNotCast,
	CasterBlock,
	SkinPose,
	Instances,
	DrawRange,
	MeshLod,
	CameraPosition,
	MeshWrite,
	// The pixel-art preset's toon lights are points: a spot, rectangle or capsule slot has no
	// toon term there, and drawing it as a point would light the wrong place.
	ShapedLightPreset,
	// The pixel-art preset has no decal pass, so a Decal-phase item would not be drawn.
	DecalPreset,
	// The pixel-art preset draws none of the tone-map phases (BeforeToneMap, AfterToneMap, Overlay).
	TonePhasePreset,
	// The light block's spot caster is no spot record of it, or makes no camera
	// (lightShape.ms perspectiveCamera).
	BadShadowSpot,
	// The light block names a spot caster and no spot map is attached (attachSpotShadow).
	SpotShadowUnattached,
	// The light block's cube caster is no point, rectangle or capsule record of it, or its range
	// does not reach past its near plane (cubeShadow.ms).
	BadCubeShadow,
	// The light block names a cube caster and no cube map is attached (attachCubeShadow).
	CubeShadowUnattached,
	// The frame has a positioned light and no view to cluster it in (setCameraView).
	ClusterViewUnset,
	// The camera block is not the view's viewProj: the lights would be clustered in another view.
	ClusterViewStale,
	// clusters.ms refused the view or a light (a zero-sized target, a light out of range).
	ClusterAssign,
	ClusterUpload,
	// The light block's cookie spot is no spot record of it, or makes no camera.
	BadCookieSpot,
	// The cookie spot's texture is not a live one of this context: released, or another's.
	StaleCookie,
	// A material's pass has a stencil and the scene depth has no stencil bits (depthStencil).
	StencilTarget,
	// A SoftParticle material outside Alpha and Additive, the lists drawn over a copy of the scene
	// depth.
	SoftParticlePhase,
	// A SoftParticle material whose blend does not weigh the colour by its alpha (SoftAdd), so the
	// fade would not show.
	SoftParticleBlend,
}

// The scene depth a renderer allocates: DepthStencil only when it opted into stencils.
export function sceneDepthFormat(stencil: boolean): PixelFormat {
	return stencil ? PixelFormat.DepthStencil : PixelFormat.Depth;
}

// Floats of the uniform pool the core reserves: camera, lights, the frame block and the late one.
export const RENDERER_UNIFORM_LENGTH: int32 =
	VERTEX_UNIFORM_LENGTH + LIGHT_UNIFORM_LENGTH + FRAME_UNIFORM_LENGTH + FRAME_UNIFORM_LENGTH;

const NO_GLOBALS: Vec<UniformBlock> = [];

function meshError(context: DrawContext, id: MeshId): RendererError {
	return context.issuedMesh(id) ? RendererError.StaleMesh : RendererError.ForeignMesh;
}

function materialError(context: DrawContext, id: MaterialId): RendererError {
	return context.issuedMaterial(id) ? RendererError.StaleMaterial : RendererError.ForeignMaterial;
}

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

// For whatever the renderer cannot see: the items moved, a material or a light changed.
export function markChanged(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("markChanged"); }
	renderer.changed = true;
}

function stopOnForeignShadow(): void {
	console.log("void3d: attachShadow with a shadow map of another draw context");
	unreachable;
}

function stopOnCullRows(rows: int32, items: int32): void {
	console.log(`void3d: beginFrame got ${rows} cull rows for ${items} ` +
		"items; the rows describe the items their owner's refresh wrote");
	unreachable;
}

function stopOnClosedShadow(call: string): void {
	console.log(`void3d: ${call} with a shadow map that was closed`);
	unreachable;
}

// A caster whose cut follows moving UVs reads the frame's time, as Heaps' shadow pass runs the
// material's UV shaders with the scene's global time.
function castWithFrame(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (shadow !== null) { shadow.globals = [shadow.cameraBlock, renderer.frameBlock]; }
}

export function attachShadow(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (renderer.closed) { stopOnClosed("attachShadow"); }
	if (shadow !== null && shadow.context !== renderer.context) { stopOnForeignShadow(); }
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("attachShadow"); }
	if (shadow !== null && shadow.kind != ShadowKind.Sun) {
		stopOnWrongShadow("attachShadow", shadow.kind);
	}
	renderer.shadow = shadow;
	castWithFrame(renderer, shadow);
	refreshGlobals(renderer);
	renderer.changed = true;
}

export function attachSpotShadow(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (renderer.closed) { stopOnClosed("attachSpotShadow"); }
	if (shadow !== null && shadow.context !== renderer.context) { stopOnForeignShadow(); }
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("attachSpotShadow"); }
	if (shadow !== null && shadow.kind != ShadowKind.Spot) {
		stopOnWrongShadow("attachSpotShadow", shadow.kind);
	}
	renderer.spotShadow = shadow;
	castWithFrame(renderer, shadow);
	refreshGlobals(renderer);
	renderer.changed = true;
}

export function attachCubeShadow(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (renderer.closed) { stopOnClosed("attachCubeShadow"); }
	if (shadow !== null && shadow.context !== renderer.context) { stopOnForeignShadow(); }
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("attachCubeShadow"); }
	if (shadow !== null && shadow.kind != ShadowKind.Cube) {
		stopOnWrongShadow("attachCubeShadow", shadow.kind);
	}
	renderer.cubeShadow = shadow;
	castWithFrame(renderer, shadow);
	refreshGlobals(renderer);
	renderer.changed = true;
}

// The renderer bakes an environment that is not baked, or lost its bake to a new GPU context, at
// beginFrame, as Heaps' Environment remakes what was disposed.
export function attachEnvironment(renderer: Renderer, environment: Environment | null): void {
	if (renderer.closed) { stopOnClosed("attachEnvironment"); }
	if (environment !== null && environment.closed) {
		console.log("void3d: attachEnvironment with an environment that was closed");
		unreachable;
	}
	renderer.environment = environment;
	renderer.changed = true;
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

export function castError(error: ProgramError): RendererError {
	return match (error) {
		ProgramError.NotDrawn => RendererError.ProgramNotCast,
		ProgramError.BlockShort => RendererError.CasterBlock,
		ProgramError.AppMaterialRow => RendererError.AppMaterialRow,
	};
}

function stopOnWrongShadow(call: string, found: ShadowKind): void {
	console.log(`void3d: ${call} with a ${found.toString()} shadow map; DirShadowMap.create ` +
		"makes the sun's, createSpot the spot's and createCube the point's");
	unreachable;
}

// The map whose block reaches the programs: the first of the sun's, the spot's and the point's,
// with the others' parts carried in (dirShadowMap.ms carryShadows).
function shadowOwner(renderer: Renderer): DirShadowMap | null {
	const sun: DirShadowMap | null = renderer.shadow;
	if (sun !== null) { return sun; }
	const spot: DirShadowMap | null = renderer.spotShadow;
	if (spot !== null) { return spot; }
	return renderer.cubeShadow;
}

function shadowGlobals(renderer: Renderer, frame: UniformBlock): Vec<UniformBlock> {
	const owner: DirShadowMap | null = shadowOwner(renderer);
	if (owner !== null) {
		return [renderer.cameraBlock, renderer.lightBlock, frame, owner.shadowBlock];
	}
	return [renderer.cameraBlock, renderer.lightBlock, frame];
}

function refreshGlobals(renderer: Renderer): void {
	renderer.sceneGlobals = shadowGlobals(renderer, renderer.frameBlock);
	renderer.lateGlobals = shadowGlobals(renderer, renderer.lateFrameBlock);
}

// h3d.scene.Scene.setElapsedTime: what the next beginFrame adds to the time.
export function setElapsedTime(renderer: Renderer, seconds: float64): void {
	if (renderer.closed) { stopOnClosed("setElapsedTime"); }
	renderer.elapsedTime = seconds;
}

// h3d.shader.pbr.ToneMapping.set_exposure: exposureExp = Math.exp(exposure).
export function exposureMultiplier(stops: float32): float32 {
	return Math.exp(stops) as float32;
}

// h3d.scene.pbr.Renderer's `toneMode`, in ToneMapping's `mode` order: the curve the exposed
// colour goes through. Heaps defaults to Reinhard; void3d to Linear, which leaves every colour
// below 1 as it was (docs/VOID3D.md, tone curves).
export enum ToneMode {
	Linear,
	Reinhard,
	Filmic,
	Neutral,
}

export function setToneMode(renderer: Renderer, mode: ToneMode): void {
	if (renderer.closed) { stopOnClosed("setToneMode"); }
	renderer.toneMode = mode;
	renderer.changed = true;
}

export function setExposure(renderer: Renderer, stops: float32): void {
	if (renderer.closed) { stopOnClosed("setExposure"); }
	if (!Number.isFinite(stops)) {
		console.log(`void3d: setExposure with ${stops} stops; an exposure is a finite number`);
		unreachable;
	}
	renderer.exposure = stops;
	renderer.changed = true;
}

// Null clears it. A fogged frame without an eye (setCameraPosition) is refused.
export function setFog(renderer: Renderer, fog: DistanceFog | null): void {
	if (renderer.closed) { stopOnClosed("setFog"); }
	const refusal: string = fog === null ? ""
		: renderer.preset == Preset.PixelArt ? "the pixel-art look has a fog of its own" : fogRefusal(fog);
	if (refusal != "") {
		console.log(`void3d: setFog: ${refusal}`);
		unreachable;
	}
	renderer.fog = fog;
	renderer.changed = true;
}

export function setCameraPosition(renderer: Renderer, eye: Vec3): void {
	if (renderer.closed) { stopOnClosed("setCameraPosition"); }
	if (!Number.isFinite(eye.x) || !Number.isFinite(eye.y) || !Number.isFinite(eye.z)) {
		console.log(
			`void3d: setCameraPosition with ${eye.x}, ${eye.y}, ${eye.z}; an eye is finite`,
		);
		unreachable;
	}
	renderer.cameraPosition = eye;
	renderer.changed = true;
}

export function setCameraView(renderer: Renderer, view: CameraView): void {
	if (renderer.closed) { stopOnClosed("setCameraView"); }
	renderer.cameraView = view;
	renderer.changed = true;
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

export function setTimeWrap(renderer: Renderer, seconds: float64): void {
	if (renderer.closed) { stopOnClosed("setTimeWrap"); }
	if (!(seconds >= 0.0)) {
		console.log(`void3d: setTimeWrap with ${seconds} seconds; 0 turns the wrap off`);
		unreachable;
	}
	renderer.timeWrap = seconds;
}

export function frameTime(time: float64, wrap: float64): float32 {
	if (wrap <= 0.0) { return time as float32; }
	return (time - Math.floor(time / wrap) * wrap) as float32;
}

// Whether the next frame could differ from the last one drawn: something was marked changed,
// the GPU context is new, an image arrived, or time passes under a key that reads it. A preset adds its own
// inputs (the view, its settings).
export function needsFrame(this renderer: Renderer): boolean {
	if (renderer.closed) { return false; }
	const moving: boolean = renderer.readsTime && renderer.elapsedTime != 0.0;
	return renderer.changed || moving || renderer.generation != contextGeneration() ||
		imagesArrived(renderer.context);
}

// Gives each item that carries a LOD pick the range of the level `camera` sees it at, or marks it
// culled when it is smaller on screen than the pick's floor. Runs before beginFrame, which then
// checks the picked range as it checks any other.
export function pickMeshLods(
	renderer: Renderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	culls: ItemCulls | null = null,
): Result<void, RendererError> {
	if (renderer.closed) { stopOnClosed("pickMeshLods"); }
	if ((camera.length as int32) != renderer.cameraBlock.length) {
		return Result.err(RendererError.CameraBlockLength);
	}
	const eye: Vec3 = vec3(camera[CAMERA_EYE], camera[CAMERA_EYE + 1], camera[CAMERA_EYE + 2]);
	if (culls !== null) {
		for (const i of culls.lods) {
			if (i >= (items.length as int32) || items[i].lod === null) { continue; }
			const done: Result<void, RendererError> = pickMeshLod(renderer, items, i, eye, camera);
			if (!done.ok) { return done; }
		}
		return Result.ok(null);
	}
	for (let i = 0; i < (items.length as int32); i++) {
		if (items[i].lod === null) { continue; }
		const done: Result<void, RendererError> = pickMeshLod(renderer, items, i, eye, camera);
		if (!done.ok) { return done; }
	}
	return Result.ok(null);
}

function pickMeshLod(
	renderer: Renderer,
	ref items: Vec<DrawItem>,
	i: int32,
	eye: Vec3,
	camera: Readonly<Span<float32>>,
): Result<void, RendererError> {
	const pick = items[i].lod;
	if (pick === null) { return Result.ok(null); }
	const source = items[i].lodSource;
	if (source !== null) {
		if (source >= i || items[source].lod === null) {
			return Result.err(RendererError.MeshLod);
		}
		items[i].lodRatio = items[source].lodRatio;
	} else {
		const own = pick.screenRatioFor(items[i].world, eye, camera[CAMERA_PROJECTION_X],
			camera[CAMERA_PROJECTION_Y], camera[CAMERA_NEAR], renderer.meshLodScale);
		if (!own.ok) { return Result.err(RendererError.MeshLod); }
		items[i].lodRatio = own.value;
	}
	const picked = pick.rangeFor(items[i].lodRatio);
	if (!picked.ok) { return Result.err(RendererError.MeshLod); }
	const range = picked.value;
	items[i].lodCulled = range === null;
	if (range !== null) { items[i].range = { base: range.base, count: range.count }; }
	return Result.ok(null);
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
	for (let i = 0; i < LIGHT_CLUSTER_GRID; i++) { renderer.lightValues[i] = lights[i]; }
	for (let i = LIGHT_COOKIE; i < LIGHT_COOKIE_MATRIX; i++) {
		renderer.lightValues[i] = lights[i];
	}
	const matrixPart: Span<float32> =
		renderer.lightValues[LIGHT_COOKIE_MATRIX..LIGHT_COOKIE_MATRIX + 16];
	if (cookieMatrix !== null) {
		cookieMatrix.writeTo(matrixPart, 0);
	} else {
		for (let i = 0; i < 16; i++) { matrixPart[i] = 0.0; }
	}
	renderer.cookie = cookie;
	const assigned: Result<ClusterAssignment, ClusterFrameError> = renderer.clusters.assignFrame(
		lights, view, !originTopLeft(), renderer.lightValues);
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

export function drawShadowPass(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
): int32 {
	if (renderer.closed) { stopOnClosed("drawShadowPass"); }
	const shadow: DirShadowMap | null = renderer.shadow;
	const spotShadow: DirShadowMap | null = renderer.spotShadow;
	const cubeShadow: DirShadowMap | null = renderer.cubeShadow;
	let casters: int32 = 0;
	if (shadow !== null) { casters = drawShadows(shadow, items, camera, lights); }
	if (spotShadow !== null) { casters = casters + drawShadows(spotShadow, items, camera, lights); }
	if (cubeShadow !== null) {
		casters = casters + drawShadows(cubeShadow, items, camera, lights);
	}
	const owner: DirShadowMap | null = shadowOwner(renderer);
	if (owner !== null) { carryShadows(owner, spotShadow, cubeShadow); }
	return casters;
}

// A frame without one of the maps binds another in its slot: the absent light's part of the
// block is zero, so its lookup answers lit before it reads the map.
function sceneTextureOf(renderer: Renderer): SceneTexture {
	const context: DrawContext = renderer.context;
	const clusters: ClusterFrame = renderer.clusters;
	const shadows: SceneTexture = {
		...shadowTextureOf(renderer),
		lightRecords: clusters.recordsView(),
		clusterRecords: clusters.clustersView(),
		clusterIndices: clusters.indicesView(),
		clusterSampler: clusters.clusterSampler(),
	};
	const cookie: TextureId = renderer.cookie;
	const drawable: boolean = cookie.isTexture() && context.hasTexture(cookie) &&
		context.textureReady(cookie.index);
	const lit: SceneTexture = {
		...shadows,
		cookieView: drawable ? context.viewOf(cookie) : renderer.clearTexelView,
		cookieSampler: drawable ? context.samplerOf(cookie) : renderer.blackCubeSampler,
		occlusion: context.standIns.whiteView,
	};
	const environment: Environment | null = renderer.environment;
	if (environment === null) {
		return {
			...lit,
			envDiffuse: renderer.blackCubeView,
			envSpecular: renderer.blackCubeView,
			envSampler: renderer.blackCubeSampler,
		};
	}
	return {
		...lit,
		envDiffuse: environment.diffuse.asTexture(),
		envSpecular: environment.specular.asTexture(),
		envSampler: environment.sampler,
	};
}

function shadowTextureOf(renderer: Renderer): SceneTexture {
	const owner: DirShadowMap | null = shadowOwner(renderer);
	if (owner === null) { return NO_SCENE_TEXTURE; }
	const first: SceneTexture = owner.sceneTexture();
	const shadow: DirShadowMap | null = renderer.shadow;
	const spotShadow: DirShadowMap | null = renderer.spotShadow;
	const cubeShadow: DirShadowMap | null = renderer.cubeShadow;
	const sun: SceneTexture = shadow === null ? first : shadow.sceneTexture();
	const spot: SceneTexture = spotShadow === null ? first : spotShadow.sceneTexture();
	const point: SceneTexture = cubeShadow === null ? first : cubeShadow.sceneTexture();
	return {
		view: sun.view, sampler: sun.sampler, spotView: spot.view, spotSampler: spot.sampler,
		cubeView: point.view,
	};
}

// fwd.Renderer's default, alpha and additive passes, into the current pass (`targets` is
// its attachment layout), with the camera and lights applied to every item and each drawn with
// the program beginFrame resolved for it: `items` must be the span that beginFrame accepted.
export function drawPassLists(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	targets: TargetLayout,
): void {
	if (renderer.closed) { stopOnClosed("drawPassLists"); }
	drawPhase(renderer, Phase.Opaque, items, targets);
	drawPhase(renderer, Phase.Alpha, items, targets);
	drawPhase(renderer, Phase.Additive, items, targets);
}

// Scene programs write linear colour exactly when the core's linearOutput says so, and only an
// Rgba16f target holds it; any other pairing shows wrong colours with no error.
function stopOnColourSpace(renderer: Renderer, targets: TargetLayout): void {
	const written: string = renderer.linearOutput ? "linear" : "encoded";
	console.log(`void3d: drawPhase writes ${written} colour into a ${targets.color0.toString()} ` +
		"target; linear colour goes into Rgba16f only, through an HDR preset");
	unreachable;
}

// fwd.Renderer's renderPass(output, get(name)): one of the lists into the current pass, for a
// preset that sends its lists to different targets. The tone-map phases are pbr.Renderer's
// draw("beforeTonemapping"), draw("afterTonemapping") and draw("overlay") (Renderer.hx:704,713,717):
// BeforeToneMap into the colour the scene passes write, AfterToneMap and Overlay into the
// tone-mapped one, which is encoded, never Rgba16f; each with the scene depth attached, which they
// test and write as a mesh drawn into the pass does (the targets carry the depth the scene
// pass stored). `depthView` is the opaque scene's depth, a texture the pass does not attach, which
// Alpha and Additive need in a frame with `softParticles`.
export function drawPhase(
	renderer: Renderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	targets: TargetLayout,
	depthView: uint32 = 0,
): void {
	if (renderer.closed) { stopOnClosed("drawPhase"); }
	if (isDecalPhase(phase)) { stopOnDecalPhase(phase); }
	const late: boolean = isLatePhase(phase);
	if (late) {
		if (targets.color0 == PixelFormat.Rgba16f) {
			stopOnLinearTarget(phase, targets);
		}
	} else if ((targets.color0 == PixelFormat.Rgba16f) != renderer.linearOutput) {
		stopOnColourSpace(renderer, targets);
	}
	if (isTonePhase(phase) && targets.depth == PixelFormat.None) {
		stopOnMissingDepth(phase);
	}
	const blended: boolean = phase == Phase.Alpha || phase == Phase.Additive;
	if (blended && renderer.softParticles && depthView == 0) {
		stopOnMissingSceneDepth(phase);
	}
	let scene: SceneTexture = { ...sceneTextureOf(renderer), depthView: depthView };
	if (renderer.occluded && phase == Phase.Opaque) { scene.occlusion = renderer.occlusion; }
	const count: int32 = renderer.phaseCount(phase);
	drawPassList(
		renderer.context, renderer.listOf(phase).indices[0..count], renderer.listOf(phase).bins[0..count], items,
		renderer.drawn, targets, late ? renderer.lateGlobals : renderer.sceneGlobals,
		scene, renderer.frameCulls, renderer.resident,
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

function stopOnLinearTarget(phase: Phase, targets: TargetLayout): void {
	console.log(`void3d: drawPhase(${phase.toString()}) into a ${targets.color0.toString()} ` +
		"target; the tone-mapped colour is encoded");
	unreachable;
}

function stopOnMissingSceneDepth(phase: Phase): void {
	console.log(`void3d: drawPhase(${phase.toString()}) with a soft particle and no scene depth to ` +
		"bind; pass a copy of the depth the opaque list left");
	unreachable;
}

function stopOnMissingDepth(phase: Phase): void {
	console.log(`void3d: drawPhase(${phase.toString()}) into a pass with no depth attachment; ` +
		"the scene depth is what it tests");
	unreachable;
}

function stopOnDecalPhase(phase: Phase): void {
	console.log(`void3d: drawPhase(${phase.toString()}) has no scene depth to bind; drawDecals ` +
		"draws the decal lists");
	unreachable;
}

// h3d.scene.pbr.Renderer's draw("beforeTonemappingDecal") and draw("afterTonemappingDecal")
// (Renderer.hx:864,873): the list of `phase` into the current pass, which has no depth
// attachment, with `depthView` (the depth target the scene was drawn into) and `depthSampler`
// bound at SCENE_DEPTH_VIEW_SLOT. The tone-mapped colour is encoded, never Rgba16f.
export function drawDecals(
	renderer: Renderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	targets: TargetLayout,
	depthView: uint32,
	depthSampler: uint32,
): void {
	if (renderer.closed) { stopOnClosed("drawDecals"); }
	if (!isDecalPhase(phase)) {
		console.log(`void3d: drawDecals(${phase.toString()}); drawPhase draws that list`);
		unreachable;
	}
	const linear: boolean = phase == Phase.Decal && renderer.linearOutput;
	if ((targets.color0 == PixelFormat.Rgba16f) != linear) {
		if (phase == Phase.Decal) { stopOnColourSpace(renderer, targets); }
		console.log(`void3d: drawDecals(DecalAfterToneMap) into a ${targets.color0.toString()} ` +
			"target; the tone-mapped colour is encoded");
		unreachable;
	}
	if (targets.depth != PixelFormat.None) {
		console.log("void3d: drawDecals into a pass with a depth attachment; the scene depth is " +
			"the texture the decals read");
		unreachable;
	}
	const scene: SceneTexture = {
		...sceneTextureOf(renderer), depthView: depthView, depthSampler: depthSampler,
	};
	const count: int32 = renderer.phaseCount(phase);
	drawPassList(
		renderer.context, renderer.listOf(phase).indices[0..count], renderer.listOf(phase).bins[0..count], items,
		renderer.drawn, targets,
		renderer.sceneGlobals, scene, renderer.frameCulls, renderer.resident,
	);
}

// How many items of `phase` the frame beginFrame accepted draws, after culling.
export function phaseCount(this renderer: Renderer, phase: Phase): int32 {
	if (renderer.closed) { stopOnClosed("phaseCount"); }
	return renderer.listOf(phase).count;
}

// Whether one of them has a material whose family reads `texture`.
export function phaseReads(
	this renderer: Renderer, phase: Phase, items: Readonly<Span<DrawItem>>, texture: TextureId,
): boolean {
	const count: int32 = renderer.phaseCount(phase);
	for (let i = 0; i < count; i++) {
		const material: MaterialId = items[renderer.listOf(phase).indices[i]].material;
		if (renderer.context.materials[material.index].appTextures.includes(texture)) { return true; }
	}
	return false;
}

function listOf(this renderer: Renderer, phase: Phase): Borrow<PassList> {
	match (phase) {
		Phase.Opaque => { return renderer.opaque; },
		Phase.Alpha => { return renderer.alpha; },
		Phase.Additive => { return renderer.additive; },
		Phase.Decal => { return renderer.decal; },
		Phase.DecalAfterToneMap => { return renderer.decalAfterToneMap; },
		Phase.BeforeToneMap => { return renderer.beforeToneMap; },
		Phase.AfterToneMap => { return renderer.afterToneMap; },
		Phase.Overlay => { return renderer.overlay; },
	}
}

// ScreenFx.render: `material` (a Fullscreen-layout material of the renderer's context, drawn
// with its own program) over the whole current pass.
export function drawScreen(
	renderer: Renderer,
	material: MaterialId,
	targets: TargetLayout,
): Result<int32, RendererError> {
	if (renderer.closed) { stopOnClosed("drawScreen"); }
	const context: DrawContext = renderer.context;
	if (!context.hasMesh(renderer.screenMesh)) {
		return Result.err(meshError(context, renderer.screenMesh));
	}
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (!context.keepsItsUniforms(material)) {
		return Result.err(RendererError.UniformsReplaced);
	}
	if (!context.keepsItsTexture(material)) { return Result.err(RendererError.TextureReplaced); }
	const program: ProgramKey = context.materials[material.index].program;
	drawItem(context, screenItem(renderer.screenMesh, material), program, targets, NO_GLOBALS);
	return Result.ok(1);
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
	const drawn: Result<ProgramKey, ProgramError> = drawnIn(material.program, renderer.preset,
		shadowed, renderer.normalMrt && material.phase == Phase.Opaque,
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
	if (!blockFits(key, material.uniforms)) {
		return Result.err(RendererError.MaterialBlock);
	}
	if (renderer.cameraPosition === null && fadesWithDistance(context, id.index, key)) {
		return Result.err(RendererError.CameraPosition);
	}
	if (key.program == Program.SoftParticle) {
		if (material.phase != Phase.Alpha && material.phase != Phase.Additive) {
			return Result.err(RendererError.SoftParticlePhase);
		}
		if (!key.premultiplied && material.pass.blendSource != Blend.SourceAlpha) {
			return Result.err(RendererError.SoftParticleBlend);
		}
	}
	const layout: VertexLayout = context.meshes[mesh.index].layout;
	if (layout != vertexLayoutOf(key)) { return Result.err(RendererError.VertexLayout); }
	if (drawsQuads(layout) && !context.meshes[mesh.index].isQuadShaped()) {
		return Result.err(RendererError.QuadMesh);
	}
	if (!texturesFit(key, material)) { return Result.err(RendererError.MaterialTexture); }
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
function texturesFit(program: ProgramKey, material: Material): boolean {
	const readsDepth: boolean =
		program.program == Program.Decal || program.program == Program.SoftParticle;
	const sceneViews: uint32 = CLUSTER_SCENE_VIEWS | (readsDepth ? SCENE_DEPTH_SCENE_VIEWS : 0) |
		(program.shadowed ? SHADOW_SCENE_VIEWS : 0) | (program.pbr ? ENV_SCENE_VIEWS : 0);
	const sceneSamplers: uint32 = CLUSTER_SCENE_SAMPLERS |
		(readsDepth ? SCENE_DEPTH_SCENE_SAMPLERS : 0) |
		(program.shadowed ? SHADOW_SCENE_SAMPLERS : 0) | (program.pbr ? ENV_SCENE_SAMPLERS : 0);
	const views: uint32 = textureSlotMask(program) & ~sceneViews;
	const samplers: uint32 = samplerSlotMask(program) & ~sceneSamplers;
	let boundViews: uint32 = 0;
	let boundSamplers: uint32 = 0;
	for (let slot = 0; slot < 4; slot++) {
		if (material.rawView(slot) != 0) { boundViews = boundViews | slotBit(slot); }
	}
	for (let slot = 0; slot < 2; slot++) {
		if (material.rawSampler(slot) != 0) { boundSamplers = boundSamplers | slotBit(slot); }
	}
	if (material.rawView(REFLECTION_VIEW_SLOT) != 0) {
		boundViews = boundViews | slotBit(REFLECTION_VIEW_SLOT);
	}
	if (material.rawSampler(REFLECTION_SAMPLER_SLOT) != 0) {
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

export function openPrepare(this renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("prepareFrame"); }
	if (renderer.prepared) {
		console.log("void3d: prepareFrame on a frame no drawToScreen or endPrepared ended");
		unreachable;
	}
	// sokol cannot nest passes, and the prepare opens its own (the door tracks which pass is
	// open, M18's screen-pass-unchecked).
	if (passState() != PassState.None) {
		console.log("void3d: prepareFrame with a pass already open; it would nest inside it");
		unreachable;
	}
	renderer.kept = false;
}

// The frame's inputs are taken here, so a change made before the screen half is kept.
export function closePrepare(renderer: Renderer): void {
	renderer.prepared = true;
	renderer.preparedFrame = frameIndex();
	renderer.changed = false;
	renderer.kept = true;
}

// Lets this sokol frame's screen half draw the targets the last prepare left, in place of a new
// prepare, when nothing that prepare read has changed since; answers whether it may.
export function keepPrepared(renderer: Renderer): boolean {
	if (renderer.closed) { stopOnClosed("recompose"); }
	if (renderer.prepared) {
		console.log("void3d: recompose on a prepared frame no drawToScreen or endPrepared ended");
		unreachable;
	}
	if (!renderer.kept || renderer.needsFrame()) { return false; }
	renderer.prepared = true;
	renderer.preparedFrame = frameIndex();
	return true;
}

export function openScreen(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	if (!renderer.prepared) {
		console.log("void3d: drawToScreen with no prepared frame; call prepareFrame first");
		unreachable;
	}
	if (passState() != PassState.Screen) {
		console.log("void3d: drawToScreen outside a screen pass; open one with beginScreenPass");
		unreachable;
	}
	// frameIndex counts sokol frames, so it is read only once a screen pass proves one is
	// being recorded; a headless caller stops above before touching it.
	if (renderer.preparedFrame != frameIndex()) {
		console.log("void3d: drawToScreen in a later sokol frame than the prepareFrame it draws");
		unreachable;
	}
	renderer.prepared = false;
}

// The end of a prepared frame the caller composites itself: Scene.setOutputTarget has no screen
// half (heaps h3d/scene/Scene.hx:586), so the target the prepare drew is the frame's whole product.
export function releasePrepared(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("endPrepared"); }
	if (!renderer.prepared) {
		console.log("void3d: endPrepared with no prepared frame; call prepareFrame first");
		unreachable;
	}
	renderer.prepared = false;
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

export function isClosed(this renderer: Renderer): boolean {
	return renderer.closed;
}

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on a renderer that was closed`);
	unreachable;
}

function stopOnLostScreenMesh(context: DrawContext, renderer: Renderer): void {
	const holders: int32 = context.meshHolders[renderer.screenMesh.index];
	console.log(`void3d: closeRenderer found its screen mesh released (${holders} holders)`);
	unreachable;
}
