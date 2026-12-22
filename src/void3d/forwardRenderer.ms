// h3d.scene.fwd.Renderer on the core, then h3d.pass.Copy to the swapchain. The scene gets its own
// colour and depth targets: the Android swapchain has no depth buffer (bridgeAndroid.c). An HDR
// preset (createHdr) draws the scene into an Rgba16f target and tone maps it into the colour
// target, as h3d.scene.pbr.Renderer draws into `hdr` and runs its ToneMapping ScreenFx into `ldr`.

import { Mat4, Vec4 } from "../math/math3d";
import {
	Program,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
	FRAME_UNIFORM_LENGTH,
} from "./gpu3d";
import {
	PixelFormat,
	formatRenderable,
	LoadAction,
	StoreAction,
	PassState,
	endPass,
	commit,
	passState,
	contextGeneration,
	depthZeroToOne,
	originTopLeft,
	viewAlive,
} from "../gpu/door";
import { BlendMode, FilterMode, Wrap, Compare } from "../gpu/state";
import { Material, Phase } from "./material";
import {
	RenderTarget,
	ColorAttachment,
	DepthAttachment,
	TargetLayout,
	Sampler,
	NO_DEPTH,
	SWAPCHAIN_LAYOUT,
	beginPass,
	beginScreenPass,
} from "../gpu/target";
import {
	DrawContext,
	DrawItem,
	MaterialId,
	MaterialError,
	HandleError,
	addMaterial,
	closePrecompile,
	openPrecompile,
	releaseMaterial,
} from "./draw";
import "./uniformPool";
import { BloomSettings } from "./bloom";
import {
	ScaledCopy, screenState, drawScaledCopy, closeScaledCopy,
} from "./screenFx";
import { SkyMode, SkyPass, drawSky, writeSkyParams, closeSky } from "./sky";
import { Environment } from "./environment";
import {
	ForwardOutlineSettings, ForwardOutlinePass, FORWARD_OUTLINE_PASS_UNIFORM_LENGTH,
	FORWARD_OUTLINE_BLOCKS, OUTLINE_SCENE_LAYOUT,
} from "./forwardOutline";
import {
	ToneMapPass,
	TONE_MAP_PASS_BLOCKS,
	TONE_MAP_PASS_UNIFORM_LENGTH,
	linearBackground,
	toneMappedBackground,
} from "./toneMap";
import {
	Renderer,
	RendererError,
	RENDERER_UNIFORM_LENGTH,
	beginFrame,
	drawPhase,
	drawDecals,
	drawScreen,
	closePrepare,
	openScreen,
	releasePrepared,
	closeRenderer,
	drawShadowPass,
	exposureMultiplier,
	pickMeshLods,
	keepPrepared,
	sceneDepthFormat,
} from "./renderer";
import { sceneCopier } from "./sceneCopyHook";
import { TextureId } from "./texture";
import { CameraView } from "./camera";
import { SceneDepth, depthCamera, noSceneDepth } from "../particles/sceneDepth";
import { ItemCulls } from "./itemCull";
import { DepthCopy, closeDepthCopy, drawSceneDepthCopy } from "./shadowCopy";
import { STEP_PICK_LODS, STEP_SHADOW_PASS, STEP_BEGIN_FRAME, stepClock, endStep } from "./frameSteps";

export interface ForwardRenderer {
	core: Renderer;
	background: Vec4;
	colorTarget: RenderTarget;
	depthTarget: RenderTarget;
	sampler: Sampler;
	// What a scaled copy to the screen reads its target through with a linear filter.
	linearSampler: Sampler;
	scaledCopy: ScaledCopy;
	sky: SkyPass;
	sceneColors: Vec<ColorAttachment>;
	sceneDepth: DepthAttachment;
	// The scene depth the stored pass left, loaded for the tone-map phases, which test it.
	toneDepth: DepthAttachment;
	// The same, loaded for the Alpha and Additive lists of a frame with soft particles.
	blendedDepth: DepthAttachment;
	decalColors: Vec<ColorAttachment>;
	toneMappedColors: Vec<ColorAttachment>;
	outlineLitColors: Vec<ColorAttachment>;
	outlineToneColors: Vec<ColorAttachment>;
	copyMaterial: MaterialId;
	overMaterial: MaterialId;
	outlineBlend: float32;
	outlineSettings: ForwardOutlineSettings;
	outline: ForwardOutlinePass | null;
	// The opaque scene's depth as a frame's soft particles read it; allocated by the first of them.
	softDepth: RenderTarget;
	softDepthCopy: DepthCopy;
	// Whether depthSeen was asked for what `seen` holds, the last frame's depth.
	keepsSeen: boolean;
	seen: SceneDepth;
	// An HDR preset's target and tone map; null for an LDR one.
	toneMap: ToneMapPass | null;
	hdrColors: Vec<ColorAttachment>;
	toneMapColors: Vec<ColorAttachment>;
	// How many times the colour and depth targets were made: the first prepare, a new size or a
	// new GPU context each add one. A caller holding the target's view (a void2d tile of
	// `colorTarget`) renews it when this differs from the value it saw, in place of a poll of
	// the image id (Heaps' `Texture.onContextLost`, which a resize does not fire).
	targetEpoch: int32;
	closed: boolean;
}

export enum ForwardError {
	UniformPoolFull,
	CameraBlockLength,
	LightBlockLength,
	ProgramNotDrawn,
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
	// RendererError.BadShadowSpot and SpotShadowUnattached, and their cube counterparts.
	BadShadowSpot,
	SpotShadowUnattached,
	BadCubeShadow,
	CubeShadowUnattached,
	// RendererError.BadCookieSpot and StaleCookie.
	BadCookieSpot,
	StaleCookie,
	TargetSize,
	// The device cannot render into an Rgba16f target (GLES3 and WebGL2 without a
	// color-buffer-float extension); there is no LDR fallback.
	HdrUnsupported,
	OutlineBlendedOpaque,
	OutlineOpaqueDepth,
	OutlineTranslucentDepthWrite,
	// RendererError.ClusterViewUnset, ClusterViewStale, ClusterAssign and ClusterUpload.
	ClusterViewUnset,
	ClusterViewStale,
	ClusterAssign,
	ClusterUpload,
	// The view set with setCameraView was resolved for another size than the scene target.
	ClusterViewSize,
	// setSky shows a sky and no environment is attached to draw it from.
	SkyWithoutEnvironment,
	// RendererError.StencilTarget, SoftParticlePhase and SoftParticleBlend.
	StencilTarget,
	SoftParticlePhase,
	SoftParticleBlend,
}

// Floats of the uniform pool the preset needs: the core's blocks, and nothing of its own.
export const FORWARD_UNIFORM_LENGTH: int32 = RENDERER_UNIFORM_LENGTH;
// Budget for plain create plus its lazily reserved outline passes.
export const FORWARD_OUTLINE_UNIFORM_LENGTH: int32 =
	FORWARD_UNIFORM_LENGTH + FORWARD_OUTLINE_PASS_UNIFORM_LENGTH;

// An HDR preset's floats: the core's blocks and the tone map's.
export const FORWARD_HDR_UNIFORM_LENGTH: int32 =
	RENDERER_UNIFORM_LENGTH + TONE_MAP_PASS_UNIFORM_LENGTH;

// The scene pass's attachments: the target half of its pipeline keys.
export const FORWARD_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.Depth,
	sampleCount: 1,
};

// An HDR preset's scene pass.
export const FORWARD_HDR_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, color0: PixelFormat.Rgba16f };

// The decal pass's: the scene's colour, kept, and no depth, which the decals read as a texture.
const FORWARD_DECAL_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, depth: PixelFormat.None };
const FORWARD_HDR_DECAL_LAYOUT: TargetLayout = { ...FORWARD_HDR_LAYOUT, depth: PixelFormat.None };

const NO_COLORS: Vec<ColorAttachment> = [];
const SOFT_DEPTH_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, color0: PixelFormat.None };

const FAR_DEPTH: float32 = 1.0;
const SCREEN_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

// Creates the core and adds the copy material to `context`. No GPU object is made here: the
// first prepareFrame makes them.
// `stencil` allocates the scene depth as DepthStencil, which a material's Pass.stencil needs.
export function create(
	this typeof ForwardRenderer,
	context: DrawContext,
	background: Vec4,
	stencil: boolean = false,
): Result<ForwardRenderer, ForwardError> {
	context.requireOpen("ForwardRenderer.create");
	return make(context, background, false, stencil);
}

// The same, drawing the scene into an Rgba16f target the preset tone maps
// (h3d.shader.pbr.ToneMapping mode 0, at the core's exposure) into `colorTarget`; scene programs
// write linear colour there, unclamped, and blend in linear light. Asks the device whether it
// renders Rgba16f, so the GPU must be set up; `context` needs FORWARD_HDR_UNIFORM_LENGTH floats.
export function createHdr(
	this typeof ForwardRenderer,
	context: DrawContext,
	background: Vec4,
	stencil: boolean = false,
): Result<ForwardRenderer, ForwardError> {
	context.requireOpen("ForwardRenderer.createHdr");
	return ForwardRenderer.createHdrWhere(
		context, background, formatRenderable(PixelFormat.Rgba16f), stencil,
	);
}

// createHdr with the device's answer given: a test gives its own.
export function createHdrWhere(
	this typeof ForwardRenderer,
	context: DrawContext,
	background: Vec4,
	rgba16fRenderable: boolean,
	stencil: boolean = false,
): Result<ForwardRenderer, ForwardError> {
	context.requireOpen("ForwardRenderer.createHdrWhere");
	if (!rgba16fRenderable) {
		return Result.err(ForwardError.HdrUnsupported);
	}
	return make(context, background, true, stencil);
}

function make(
	context: DrawContext,
	background: Vec4,
	hdr: boolean,
	stencil: boolean,
): Result<ForwardRenderer, ForwardError> {
	let blocks: Vec<int32> =
		[VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, FRAME_UNIFORM_LENGTH, FRAME_UNIFORM_LENGTH];
	for (const length of TONE_MAP_PASS_BLOCKS) { blocks.push(length); }
	if (hdr && !context.uniforms.fits(blocks).ok) {
		return Result.err(ForwardError.UniformPoolFull);
	}
	const core: Result<Renderer, RendererError> = Renderer.create(context);
	if (!core.ok) {
		return Result.err(fromCore(core.error));
	}
	const copy: Result<MaterialId, MaterialError> =
		addMaterial(context, Material.plain(Program.Copy, screenState(), Phase.Opaque));
	if (!copy.ok) { unreachable; }
	const over: Result<MaterialId, MaterialError> = addMaterial(context, Material.plain(
		Program.Copy, screenState().withBlendMode(BlendMode.AlphaAdd), Phase.Opaque,
	));
	if (!over.ok) { unreachable; }
	const toneMap: ToneMapPass | null = hdr ? ToneMapPass.reserve(context) : null;
	let made: ForwardRenderer = {
		core: core.value,
		background: background,
		colorTarget: RenderTarget.unallocated(PixelFormat.Rgba8, true),
		depthTarget: RenderTarget.unallocated(sceneDepthFormat(stencil), true),
		sampler: { filter: FilterMode.Nearest, wrap: Wrap.Clamp, handle: 0 },
		linearSampler: { filter: FilterMode.Linear, wrap: Wrap.Clamp, handle: 0 },
		scaledCopy: ScaledCopy.empty(),
		sky: SkyPass.hidden(),
		sceneColors: new Array(1),
		sceneDepth: NO_DEPTH,
		toneDepth: NO_DEPTH,
		blendedDepth: NO_DEPTH,
		decalColors: new Array(1),
		toneMappedColors: new Array(1),
		outlineLitColors: new Array(1),
		outlineToneColors: new Array(1),
		copyMaterial: copy.value,
		overMaterial: over.value,
		outlineBlend: 0.0,
		outlineSettings: ForwardOutlineSettings.defaults(),
		outline: null,
		softDepth: RenderTarget.unallocated(PixelFormat.Depth, true),
		softDepthCopy: DepthCopy.empty(),
		keepsSeen: false,
		seen: noSceneDepth(),
		toneMap: toneMap,
		hdrColors: new Array(1),
		toneMapColors: new Array(1),
		targetEpoch: 0,
		closed: false,
	};
	made.core.linearOutput = hdr;
	made.core.depthStencil = stencil;
	return Result.ok(made);
}

// The scene pass's layout with the depth this renderer allocates.
export function sceneLayout(this renderer: ForwardRenderer): TargetLayout {
	const layout: TargetLayout = renderer.toneMap !== null ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT;
	return { ...layout, depth: sceneDepthFormat(renderer.core.depthStencil) };
}


function fromCore(error: RendererError): ForwardError {
	return match (error) {
		RendererError.UniformPoolFull => ForwardError.UniformPoolFull,
		RendererError.CameraBlockLength => ForwardError.CameraBlockLength,
		RendererError.LightBlockLength => ForwardError.LightBlockLength,
		RendererError.ProgramNotDrawn => ForwardError.ProgramNotDrawn,
		RendererError.AppMaterialRow => ForwardError.AppMaterialRow,
		RendererError.MaterialBlock => ForwardError.MaterialBlock,
		RendererError.VertexLayout => ForwardError.VertexLayout,
		RendererError.MaterialTexture => ForwardError.MaterialTexture,
		RendererError.QuadMesh => ForwardError.QuadMesh,
		RendererError.UniformsReplaced => ForwardError.UniformsReplaced,
		RendererError.TextureReplaced => ForwardError.TextureReplaced,
		RendererError.StaleMesh => ForwardError.StaleMesh,
		RendererError.StaleMaterial => ForwardError.StaleMaterial,
		RendererError.ForeignMesh => ForwardError.ForeignMesh,
		RendererError.ForeignMaterial => ForwardError.ForeignMaterial,
		RendererError.ProgramNotCast => ForwardError.ProgramNotCast,
		RendererError.CasterBlock => ForwardError.CasterBlock,
		RendererError.SkinPose => ForwardError.SkinPose,
		RendererError.Instances => ForwardError.Instances,
		RendererError.DrawRange => ForwardError.DrawRange,
		RendererError.MeshLod => ForwardError.MeshLod,
		RendererError.CameraPosition => ForwardError.CameraPosition,
		RendererError.MeshWrite => ForwardError.MeshWrite,
		RendererError.ShapedLightPreset => { unreachable; },
		RendererError.DecalPreset => { unreachable; },
		RendererError.TonePhasePreset => { unreachable; },
		RendererError.BadShadowSpot => ForwardError.BadShadowSpot,
		RendererError.SpotShadowUnattached => ForwardError.SpotShadowUnattached,
		RendererError.BadCubeShadow => ForwardError.BadCubeShadow,
		RendererError.CubeShadowUnattached => ForwardError.CubeShadowUnattached,
		RendererError.BadCookieSpot => ForwardError.BadCookieSpot,
		RendererError.StaleCookie => ForwardError.StaleCookie,
		RendererError.ClusterViewUnset => ForwardError.ClusterViewUnset,
		RendererError.ClusterViewStale => ForwardError.ClusterViewStale,
		RendererError.ClusterAssign => ForwardError.ClusterAssign,
		RendererError.ClusterUpload => ForwardError.ClusterUpload,
		RendererError.StencilTarget => ForwardError.StencilTarget,
		RendererError.SoftParticlePhase => ForwardError.SoftParticlePhase,
		RendererError.SoftParticleBlend => ForwardError.SoftParticleBlend,
	};
}

function adoptContext(renderer: ForwardRenderer): void {
	renderer.sampler = Sampler.create(renderer.sampler.filter, renderer.sampler.wrap);
	renderer.linearSampler =
		Sampler.create(renderer.linearSampler.filter, renderer.linearSampler.wrap);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) { toneMap.bloom.adoptContext(); }
	const outline: ForwardOutlinePass | null = renderer.outline;
	if (outline !== null) { outline.adoptContext(); }
}

function resizeTargets(renderer: ForwardRenderer, width: int32, height: int32): void {
	const color: RenderTarget = renderer.colorTarget;
	if (color.image != 0 && color.generation == contextGeneration() &&
		color.width == width && color.height == height) {
		return;
	}
	renderer.colorTarget.resize(width, height);
	renderer.depthTarget.resize(width, height);
	renderer.targetEpoch = renderer.targetEpoch + 1;
	renderer.sceneColors[0] = renderer.colorTarget.asColor(LoadAction.Clear, renderer.background);
	renderer.sceneDepth =
		renderer.depthTarget.asDepth(
			LoadAction.Clear, FAR_DEPTH, StoreAction.DontCare, renderer.core.depthStencil ? 0 : null,
		);
	renderer.toneDepth =
		renderer.depthTarget.asDepth(LoadAction.Load, FAR_DEPTH, StoreAction.Store);
	renderer.blendedDepth = renderer.toneDepth;
	renderer.decalColors[0] = renderer.colorTarget.asColor(LoadAction.Load, SCREEN_CLEAR);
	renderer.toneMappedColors[0] = renderer.colorTarget.asColor(LoadAction.Load, SCREEN_CLEAR);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) { return; }
	toneMap.target.resize(width, height);
	renderer.decalColors[0] = toneMap.target.asColor(LoadAction.Load, SCREEN_CLEAR);
	renderer.hdrColors[0] =
		toneMap.target.asColor(LoadAction.Clear, linearBackground(renderer.background));
	renderer.toneMapColors[0] = renderer.colorTarget.asColor(LoadAction.DontCare, SCREEN_CLEAR);
}

function screenMaterialError(renderer: ForwardRenderer, material: MaterialId): ForwardError | null {
	const context: DrawContext = renderer.core.context;
	if (!context.hasMaterial(material)) {
		const issued: boolean = context.issuedMaterial(material);
		return issued ? ForwardError.StaleMaterial : ForwardError.ForeignMaterial;
	}
	if (!context.keepsItsTexture(material)) {
		return ForwardError.TextureReplaced;
	}
	if (!context.keepsItsUniforms(material)) {
		return ForwardError.UniformsReplaced;
	}
	return null;
}

// One frame at the framebuffer's `width` × `height`: `items` index the meshes and materials of
// the context the preset was made on; `camera` and `lights` are the scene programs' uniform
// blocks (shader3d.ms VertexParams, LightParams). Answers how many items it was given.
// An item whose material names a program the core does not draw refuses the frame before
// anything changes.
export function prepareFrame(
	renderer: ForwardRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	width: int32,
	height: int32,
	culls: ItemCulls | null = null,
): Result<int32, ForwardError> {
	if (renderer.closed) { stopOnClosed("prepareFrame"); }
	if (!Number.isFinite(renderer.outlineBlend) ||
		renderer.outlineBlend < 0.0 || renderer.outlineBlend > 1.0) {
		console.log("void3d: prepareFrame needs a finite outlineBlend in [0,1]; " +
			"setOutlineBlend validates it");
		unreachable;
	}
	if (renderer.outlineBlend > 0.0 &&
		(renderer.outline === null || !renderer.outlineSettings.valid())) {
		console.log("void3d: prepareFrame needs outline holders and valid outlineSettings; " +
			"setOutlineBlend and setOutlineSettings validate them");
		unreachable;
	}
	renderer.core.openPrepare();
	const context: DrawContext = renderer.core.context;
	if (width <= 0 || height <= 0) {
		return Result.err(ForwardError.TargetSize);
	}
	const copyError: ForwardError | null = screenMaterialError(renderer, renderer.copyMaterial);
	if (copyError !== null) { return Result.err(copyError); }
	const overError: ForwardError | null = screenMaterialError(renderer, renderer.overMaterial);
	if (overError !== null) { return Result.err(overError); }
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		const toneMapError: ForwardError | null = screenMaterialError(renderer, toneMap.material);
		if (toneMapError !== null) { return Result.err(toneMapError); }
		const first: ForwardError | null = screenMaterialError(renderer, toneMap.bloom.first);
		if (first !== null) { return Result.err(first); }
		const down: ForwardError | null = screenMaterialError(renderer, toneMap.bloom.down);
		if (down !== null) { return Result.err(down); }
		const up: ForwardError | null = screenMaterialError(renderer, toneMap.bloom.up);
		if (up !== null) { return Result.err(up); }
	}
	const outline: ForwardOutlinePass | null = renderer.outline;
	const outlined: boolean = renderer.outlineBlend > 0.0 && outline !== null;
	if (outlined && outline !== null) {
		const maskError: ForwardError | null = screenMaterialError(renderer, outline.maskMaterial);
		if (maskError !== null) { return Result.err(maskError); }
		const mixError: ForwardError | null = screenMaterialError(renderer, outline.mixMaterial);
		if (mixError !== null) { return Result.err(mixError); }
		const widthError: ForwardError | null =
			screenMaterialError(renderer, outline.widthMaterial);
		if (widthError !== null) { return Result.err(widthError); }
		const phases: ForwardError | null = outlinePhases(renderer.core.context, items);
		if (phases !== null) { return Result.err(phases); }
	}
	const environment: Environment | null = renderer.core.environment;
	if (renderer.sky.shows() && environment === null) {
		return Result.err(ForwardError.SkyWithoutEnvironment);
	}
	renderer.core.normalMrt = outlined;
	const clusterView: CameraView | null = renderer.core.cameraView;
	if (clusterView !== null &&
		(clusterView.texelWidth != width || clusterView.texelHeight != height)) {
		return Result.err(ForwardError.ClusterViewSize);
	}
	const pickStart: float64 = stepClock();
	const picked: Result<void, RendererError> = pickMeshLods(renderer.core, items, camera, culls);
	const _picked: float64 = endStep(STEP_PICK_LODS, pickStart);
	if (!picked.ok) { return Result.err(fromCore(picked.error)); }
	const beginStart: float64 = stepClock();
	const began: Result<boolean, RendererError> =
		beginFrame(renderer.core, items, camera, lights, culls);
	const _begun: float64 = endStep(STEP_BEGIN_FRAME, beginStart);
	if (!began.ok) { return Result.err(fromCore(began.error)); }
	if (began.value) {
		adoptContext(renderer);
	}
	resizeTargets(renderer, width, height);
	if (renderer.toneMap === null) {
		const core: Renderer = renderer.core;
		renderer.sceneColors[0].clear = toneMappedBackground(
			renderer.background, exposureMultiplier(core.exposure), core.toneMode,
		);
	} else {
		renderer.hdrColors[0].clear = linearBackground(renderer.background);
	}
	if (renderer.sky.shows() && environment !== null) {
		writeSkyParams(renderer.sky, environment, camera, renderer.core.frameValues);
	}
	context.materials[renderer.copyMaterial.index].texture0 = renderer.colorTarget.asTexture();
	context.materials[renderer.copyMaterial.index].sampler0 = renderer.sampler.asHandle();
	context.materials[renderer.overMaterial.index].texture0 = renderer.colorTarget.asTexture();
	context.materials[renderer.overMaterial.index].sampler0 = renderer.sampler.asHandle();
	if (toneMap !== null) {
		toneMap.prepare(renderer.core, renderer.sampler.asHandle());
	}

	const shadowStart: float64 = stepClock();
	const _casters: int32 = drawShadowPass(renderer.core, items, camera, lights);
	const _shadowed: float64 = endStep(STEP_SHADOW_PASS, shadowStart);
	const keepsDepth: boolean = renderer.keepsSeen || renderer.core.phaseCount(Phase.Decal) +
		renderer.core.phaseCount(Phase.DecalAfterToneMap) + renderer.core.phaseCount(Phase.BeforeToneMap) +
		renderer.core.phaseCount(Phase.AfterToneMap) + renderer.core.phaseCount(Phase.Overlay) > 0;
	const lookedThrough: boolean = !outlined && looksThrough(renderer.core, items);
	renderer.sceneDepth.store = keepsDepth || renderer.core.softParticles || lookedThrough ?
		StoreAction.Store : StoreAction.DontCare;
	renderer.blendedDepth.store = keepsDepth ? StoreAction.Store : StoreAction.DontCare;
	if (outlined && outline !== null) {
		drawOutlined(renderer, outline, items, width, height);
	} else if (toneMap !== null) {
		drawSceneLists(renderer, items, renderer.hdrColors, lookedThrough ? toneMap.target : null);
		drawTail(renderer, items, renderer.decalColors, renderer.toneMapColors,
			renderer.toneMappedColors, renderer.toneDepth, renderer.depthTarget.asTexture());
	} else {
		drawSceneLists(renderer, items, renderer.sceneColors, lookedThrough ? renderer.colorTarget : null);
		drawTail(renderer, items, renderer.decalColors, renderer.toneMapColors,
			renderer.toneMappedColors, renderer.toneDepth, renderer.depthTarget.asTexture());
	}
	if (renderer.keepsSeen) {
		const depth: RenderTarget = outlined && outline !== null ? outline.depth : renderer.depthTarget;
		renderer.seen = {
			view: depth.asTexture(),
			camera: depthCamera(viewProjOf(camera), width, height, originTopLeft(), depthZeroToOne()),
		};
	}
	closePrepare(renderer.core);
	return Result.ok((items.length as int32) - renderer.core.culledCount);
}

// The last prepared frame's depth and camera, for a particle system that collides with what was drawn
// (ParticleSystem.sceneDepth); it holds no depth until the frame after the first call. A frame stores
// its depth from then on, which a tiled GPU otherwise skips.
export function depthSeen(this renderer: ForwardRenderer): SceneDepth {
	renderer.keepsSeen = true;
	return viewAlive(renderer.seen.view) ? renderer.seen : noSceneDepth();
}

function viewProjOf(camera: Readonly<Span<float32>>): Mat4 {
	return {
		m11: camera[0], m12: camera[1], m13: camera[2], m14: camera[3],
		m21: camera[4], m22: camera[5], m23: camera[6], m24: camera[7],
		m31: camera[8], m32: camera[9], m33: camera[10], m34: camera[11],
		m41: camera[12], m42: camera[13], m43: camera[14], m44: camera[15],
	};
}

// The core's three lists, with the sky after the opaque one, so only what nothing opaque covered
// shows it and translucent items blend over it. One pass, or two in a frame with soft particles or
// with a translucent item that looks through to what is behind it. Soft particles read the depth the
// first one left, copied between them after the sky as URP's DepthCopySchedule.AfterSkybox does
// (UniversalRendererRenderGraph.cs:1281), because WebGL2 refuses to sample the depth a pass attaches;
// `behind` is the colour the first one drew, which is copied there too (sceneCopy.ms).
function drawSceneLists(
	renderer: ForwardRenderer,
	items: Readonly<Span<DrawItem>>,
	colors: Readonly<Span<ColorAttachment>>,
	behind: RenderTarget | null,
): void {
	const core: Renderer = renderer.core;
	const layout: TargetLayout = renderer.sceneLayout();
	beginPass(colors, renderer.sceneDepth);
	drawPhase(core, Phase.Opaque, items, layout);
	drawSkyPass(renderer, layout);
	let depthView: uint32 = 0;
	if (core.softParticles || behind !== null) {
		endPass();
		if (core.softParticles) { depthView = copySoftDepth(renderer, renderer.depthTarget); }
		if (behind !== null) { takeBehind(renderer, behind); }
		beginPass(renderer.decalColors, renderer.blendedDepth);
	}
	drawPhase(core, Phase.Alpha, items, layout, depthView);
	drawPhase(core, Phase.Additive, items, layout, depthView);
	endPass();
}

function copySoftDepth(renderer: ForwardRenderer, depth: RenderTarget): uint32 {
	renderer.softDepth.resize(depth.width, depth.height);
	beginPass(NO_COLORS,
		renderer.softDepth.asDepth(LoadAction.DontCare, FAR_DEPTH, StoreAction.Store));
	drawSceneDepthCopy(renderer.softDepthCopy, depth.asTexture(), SOFT_DEPTH_LAYOUT);
	endPass();
	return renderer.softDepth.asTexture();
}

function looksThrough(core: Renderer, items: Readonly<Span<DrawItem>>): boolean {
	const copier = sceneCopier();
	const copied: TextureId | null = copier === null ? null : copier.texture(core.context);
	return copied !== null && core.phaseReads(Phase.Alpha, items, copied);
}

function takeBehind(renderer: ForwardRenderer, scene: RenderTarget): void {
	const copier = sceneCopier();
	if (copier !== null) { copier.take(renderer.core.context, scene, screenTriangle(renderer)); }
}

function drawSkyPass(renderer: ForwardRenderer, layout: TargetLayout): void {
	const environment: Environment | null = renderer.core.environment;
	if (!renderer.sky.shows() || environment === null) { return; }
	drawSky(renderer.sky, environment, screenTriangle(renderer), layout);
}

function screenTriangle(renderer: ForwardRenderer): uint32 {
	const core: Renderer = renderer.core;
	return core.context.meshes[core.screenMesh.index].vertexBuffer;
}

function stopOnScreenDraw(error: RendererError): void {
	if (error == RendererError.ForeignMesh || error == RendererError.ForeignMaterial) {
		console.log("void3d: drawToScreen with a copy material or screen mesh of another context");
		unreachable;
	}
	console.log(
		"void3d: drawToScreen after the preset's copy material, texture or screen mesh changed",
	);
	unreachable;
}

// Into the screen pass the caller has open: its pipelines are keyed on SWAPCHAIN_LAYOUT.
// Copy preserves the final premultiplied RGBA, including an outlined transparent clear.
export function drawToScreen(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	copyToScreen(renderer, renderer.copyMaterial);
}

// Heaps' Copy.run with a blend (h3d/pass/Copy.hx), premultiplied over the screen pass.
export function drawOverScreen(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("drawOverScreen"); }
	copyToScreen(renderer, renderer.overMaterial);
}

function copyToScreen(renderer: ForwardRenderer, material: MaterialId): void {
	openScreen(renderer.core);
	const copied: Result<int32, RendererError> =
		drawScreen(renderer.core, material, SWAPCHAIN_LAYOUT);
	if (!copied.ok) { stopOnScreenDraw(copied.error); }
}

// drawToScreen and drawOverScreen stretching the target over a screen pass of `screenWidth` x
// `screenHeight` pixels, so a frame prepared at a fraction of the screen's size fills it; `filter`
// is how the target is read between its texels.
export function drawToScreenScaled(
	renderer: ForwardRenderer,
	screenWidth: int32,
	screenHeight: int32,
	filter: FilterMode,
): void {
	if (renderer.closed) { stopOnClosed("drawToScreenScaled"); }
	scaledToScreen(renderer, screenWidth, screenHeight, filter, false);
}

export function drawOverScreenScaled(
	renderer: ForwardRenderer,
	screenWidth: int32,
	screenHeight: int32,
	filter: FilterMode,
): void {
	if (renderer.closed) { stopOnClosed("drawOverScreenScaled"); }
	scaledToScreen(renderer, screenWidth, screenHeight, filter, true);
}

function scaledToScreen(
	renderer: ForwardRenderer,
	screenWidth: int32,
	screenHeight: int32,
	filter: FilterMode,
	over: boolean,
): void {
	openScreen(renderer.core);
	const sampler: Sampler =
		filter == FilterMode.Linear ? renderer.linearSampler : renderer.sampler;
	drawScaledCopy(renderer.scaledCopy, renderer.colorTarget.asTexture(), sampler.asHandle(),
		screenTriangle(renderer), screenWidth, screenHeight, over, SWAPCHAIN_LAYOUT);
}

// Lets this sokol frame's drawToScreen or drawOverScreen draw the frame the last prepareFrame left
// in `colorTarget`, without preparing again, when the target is still `width` x `height` on this
// GPU context and nothing the prepare read has changed (needsFrame). False means call prepareFrame.
export function recompose(renderer: ForwardRenderer, width: int32, height: int32): boolean {
	if (renderer.closed) { stopOnClosed("recompose"); }
	const target: RenderTarget = renderer.colorTarget;
	const current: boolean = target.image != 0 && target.generation == contextGeneration() &&
		target.width == width && target.height == height;
	return current && keepPrepared(renderer.core);
}

// The clear colour of the next frame, as `background` at create.
export function setBackground(renderer: ForwardRenderer, background: Vec4): void {
	if (renderer.closed) { stopOnClosed("setBackground"); }
	renderer.background = background;
	renderer.core.changed = true;
}

// Draws the attached environment behind the scene: `mode` names its cube, `blur` in [0, 1] reads
// the specular cube at that roughness instead of the sharp source. A frame showing a sky with no
// environment attached is refused (ForwardError.SkyWithoutEnvironment).
export function setSky(renderer: ForwardRenderer, mode: SkyMode, blur: float32 = 0.0): void {
	if (renderer.closed) { stopOnClosed("setSky"); }
	if (!Number.isFinite(blur) || blur < 0.0 || blur > 1.0) {
		console.log("void3d: setSky needs a finite blur in [0,1]");
		unreachable;
	}
	renderer.sky.mode = mode;
	renderer.sky.blur = blur;
	renderer.core.changed = true;
}

// Ends a prepared frame whose `colorTarget` the caller composites itself, in place of
// drawToScreen; the next prepareFrame is then allowed.
export function endPrepared(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("endPrepared"); }
	releasePrepared(renderer.core);
}

// prepareFrame's work for a scene the host does not show yet, as PlayCanvas' AppBase.precompile
// prepares the next frame's shaders before it renders (src/framework/app-base.js:1260-1398
// @e8346e7): pipelines are built until `budgetMs` has passed, one at least, and a draw whose
// pipeline is still unbuilt is held back. Answers how many were; a host calls it once a frame
// until it answers 0, then shows the scene with nothing left to build.
export function precompileFrame(
	renderer: ForwardRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	width: int32,
	height: int32,
	budgetMs: float64,
): Result<int32, ForwardError> {
	openPrecompile(budgetMs);
	const frame: Result<int32, ForwardError> = prepareFrame(renderer, items, camera, lights, width, height);
	const held: int32 = closePrecompile();
	if (!frame.ok) { return Result.err(frame.error); }
	endPrepared(renderer);
	return Result.ok(held);
}

export function renderFrame(
	renderer: ForwardRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	width: int32,
	height: int32,
	culls: ItemCulls | null = null,
): Result<int32, ForwardError> {
	const drawn: int32 =
		try prepareFrame(renderer, items, camera, lights, width, height, culls);
	beginScreenPass(SCREEN_CLEAR);
	drawToScreen(renderer);
	endPass();
	commit();
	return Result.ok(drawn);
}

export function closeForward(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("closeForward"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeForward with a pass open; endPass ends it");
		unreachable;
	}
	renderer.colorTarget.close();
	renderer.depthTarget.close();
	renderer.softDepth.close();
	closeDepthCopy(renderer.softDepthCopy);
	renderer.sampler = renderer.sampler.released();
	renderer.linearSampler = renderer.linearSampler.released();
	closeSky(renderer.sky);
	closeScaledCopy(renderer.scaledCopy);
	const outline: ForwardOutlinePass | null = renderer.outline;
	if (outline !== null) { outline.close(renderer.core.context); }
	const copy: Result<int32, HandleError> =
		releaseMaterial(renderer.core.context, renderer.copyMaterial);
	if (!copy.ok) {
		console.log(`void3d: closeForward found its copy material ${copy.error.toString()}`);
		unreachable;
	}
	const over: Result<int32, HandleError> =
		releaseMaterial(renderer.core.context, renderer.overMaterial);
	if (!over.ok) {
		console.log(`void3d: closeForward found its over material ${over.error.toString()}`);
		unreachable;
	}
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) { toneMap.close(renderer.core.context, "closeForward"); }
	if (!renderer.core.isClosed()) { closeRenderer(renderer.core); }
	renderer.closed = true;
}

// Bevy's Bloom on an HDR preset's target, before the tone map; null turns it off and releases its
// mips. An LDR preset has no HDR target to bloom.
export function setBloom(renderer: ForwardRenderer, settings: BloomSettings | null): void {
	if (renderer.closed) { stopOnClosed("setBloom"); }
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		toneMap.bloom.setSettings(renderer.core.context, settings);
		renderer.core.changed = true;
		return;
	}
	console.log("void3d: setBloom on a forward preset made by create; bloom needs createHdr");
	unreachable;
}

export function isClosed(this renderer: ForwardRenderer): boolean {
	return renderer.closed;
}

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on a forward preset that was closed`);
	unreachable;
}

// Per-frame scalar, like setExposure. Zero uses the original pass and program keys exactly.
// Enabling reserves CPU holders only; first prepare allocates full-frame GPU targets.
export function setOutlineBlend(renderer: ForwardRenderer, blend: float32): void {
	if (renderer.closed) { stopOnClosed("setOutlineBlend"); }
	if (!Number.isFinite(blend) || blend < 0.0 || blend > 1.0) {
		console.log("void3d: setOutlineBlend needs a finite blend in [0,1]");
		unreachable;
	}
	if (blend > 0.0 && renderer.outline === null) {
		const context: DrawContext = renderer.core.context;
		context.requireOpen("setOutlineBlend");
		if (!context.uniforms.fits(FORWARD_OUTLINE_BLOCKS).ok) {
			console.log("void3d: setOutlineBlend needs FORWARD_OUTLINE_PASS_UNIFORM_LENGTH " +
				"additional uniform floats; FORWARD_OUTLINE_UNIFORM_LENGTH budgets plain create");
			unreachable;
		}
		renderer.outline = ForwardOutlinePass.reserve(context);
	}
	renderer.outlineBlend = blend;
	renderer.core.changed = true;
}

export function setOutlineSettings(
	renderer: ForwardRenderer,
	settings: ForwardOutlineSettings,
): void {
	if (renderer.closed) { stopOnClosed("setOutlineSettings"); }
	if (!settings.valid()) {
		console.log("void3d: setOutlineSettings needs finite straight RGBA [0,1], " +
			"pixelWidth [1,16], depthThreshold (0,1], normalThreshold [-1,1]");
		unreachable;
	}
	renderer.outlineSettings = settings;
	renderer.core.changed = true;
}

function outlinePhases(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
): ForwardError | null {
	for (const item of items) {
		if (!context.hasMaterial(item.material)) { continue; }
		const material: Borrow<Material> = context.materials[item.material.index];
		if (material.phase == Phase.Opaque) {
			if (material.pass.blends()) { return ForwardError.OutlineBlendedOpaque; }
			if (!material.pass.depthWrite ||
				(material.pass.depthTest != Compare.Less &&
					material.pass.depthTest != Compare.LessEqual)) {
				return ForwardError.OutlineOpaqueDepth;
			}
		} else if (material.pass.depthWrite) {
			return ForwardError.OutlineTranslucentDepthWrite;
		}
	}
	return null;
}

// The decal pass of `phase` over the colour `colors` keeps, reading the scene's depth at
// `depthView`: the lit colour for Decal, the tone-mapped one for DecalAfterToneMap.
function drawSceneDecals(
	renderer: ForwardRenderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	colors: Readonly<Span<ColorAttachment>>,
	depthView: uint32,
): void {
	const core: Renderer = renderer.core;
	if (core.phaseCount(phase) == 0) { return; }
	const layout: TargetLayout = phase == Phase.Decal && core.linearOutput ?
		FORWARD_HDR_DECAL_LAYOUT : FORWARD_DECAL_LAYOUT;
	beginPass(colors, NO_DEPTH);
	drawDecals(core, phase, items, layout, depthView, renderer.sampler.asHandle());
	endPass();
}

// The steps after the scene lists, in pbr.Renderer's order (Renderer.hx:702-717): the decals and
// the items of BeforeToneMap over the lit colour, the tone map when the scene was drawn into an
// HDR target, then the decals, the items of AfterToneMap and the Overlay over the tone-mapped
// colour, which a preset with no tone map pass leaves in the scene colour itself.
export enum TailStage {
	Decal,
	BeforeToneMap,
	ToneMap,
	DecalAfterToneMap,
	AfterToneMap,
	Overlay,
}

const HDR_TAIL: Vec<TailStage> = [
	TailStage.Decal, TailStage.BeforeToneMap, TailStage.ToneMap, TailStage.DecalAfterToneMap,
	TailStage.AfterToneMap, TailStage.Overlay,
];
const LDR_TAIL: Vec<TailStage> = [
	TailStage.Decal, TailStage.BeforeToneMap, TailStage.DecalAfterToneMap,
	TailStage.AfterToneMap, TailStage.Overlay,
];

export function tailStageCount(hdr: boolean): int32 {
	return (hdr ? HDR_TAIL.length : LDR_TAIL.length) as int32;
}

export function tailStageAt(hdr: boolean, at: int32): TailStage {
	return hdr ? HDR_TAIL[at] : LDR_TAIL[at];
}

// Each stage into the colour it belongs to: `before` the lit one, `toneMapped` what the tone map
// writes, `after` the tone-mapped one; `depth` is the scene depth the scene pass stored, loaded for
// the items that test it, and `depthView` the same depth sampled by the decals.
function drawTail(
	renderer: ForwardRenderer,
	items: Readonly<Span<DrawItem>>,
	before: Readonly<Span<ColorAttachment>>,
	toneMapped: Readonly<Span<ColorAttachment>>,
	after: Readonly<Span<ColorAttachment>>,
	depth: DepthAttachment,
	depthView: uint32,
): void {
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const hdr: boolean = toneMap !== null;
	for (let at = 0; at < tailStageCount(hdr); at++) {
		match (tailStageAt(hdr, at)) {
			TailStage.Decal => drawSceneDecals(renderer, Phase.Decal, items, before, depthView),
			TailStage.BeforeToneMap =>
				drawToneMapPhase(renderer, Phase.BeforeToneMap, items, before, depth),
			TailStage.ToneMap => {
				if (toneMap === null) { unreachable; }
				toneMap.draw(renderer.core, toneMapped);
			},
			TailStage.DecalAfterToneMap =>
				drawSceneDecals(renderer, Phase.DecalAfterToneMap, items, after, depthView),
			TailStage.AfterToneMap =>
				drawToneMapPhase(renderer, Phase.AfterToneMap, items, after, depth),
			TailStage.Overlay => drawToneMapPhase(renderer, Phase.Overlay, items, after, depth),
		};
	}
}

// The list of `phase` (BeforeToneMap, AfterToneMap or Overlay) over the colour `colors` keeps,
// with `depth`, the scene depth the scene pass stored, attached and loaded.
function drawToneMapPhase(
	renderer: ForwardRenderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	colors: Readonly<Span<ColorAttachment>>,
	depth: DepthAttachment,
): void {
	const core: Renderer = renderer.core;
	if (core.phaseCount(phase) == 0) { return; }
	const linear: boolean = phase == Phase.BeforeToneMap && core.linearOutput;
	const layout: TargetLayout = {
		...(linear ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT),
		depth: sceneDepthFormat(core.depthStencil),
	};
	beginPass(colors, depth);
	drawPhase(core, phase, items, layout);
	endPass();
}

function drawOutlined(
	renderer: ForwardRenderer,
	outline: ForwardOutlinePass,
	items: Readonly<Span<DrawItem>>,
	width: int32,
	height: int32,
): void {
	const core: Renderer = renderer.core;
	if (outline.linearSampler.handle == 0) { outline.adoptContext(); }
	outline.resize(width, height, renderer.outlineSettings.pixelWidth != 2.0);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const hdr: boolean = toneMap !== null;
	const opaqueLayout: TargetLayout = hdr ?
		{ ...OUTLINE_SCENE_LAYOUT, color0: PixelFormat.Rgba16f } : OUTLINE_SCENE_LAYOUT;
	if (toneMap !== null) {
		outline.sceneColors[0] = toneMap.target.asColor(LoadAction.Clear,
			linearBackground(renderer.background));
		outline.translucentColors[0] = toneMap.target.asColor(LoadAction.Load, SCREEN_CLEAR);
	} else {
		outline.sceneColors[0].clear = renderer.sceneColors[0].clear;
	}
	beginPass(outline.sceneColors, outline.sceneDepth);
	drawPhase(core, Phase.Opaque, items, opaqueLayout);
	endPass();
	if (core.phaseCount(Phase.Alpha) + core.phaseCount(Phase.Additive) > 0 ||
		renderer.sky.shows()) {
		const depthView: uint32 = core.softParticles ? copySoftDepth(renderer, outline.depth) : 0;
		beginPass(outline.translucentColors, outline.translucentDepth);
		const layout: TargetLayout = hdr ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT;
		drawSkyPass(renderer, layout);
		if (looksThrough(core, items)) {
			endPass();
			takeBehind(renderer, toneMap === null ? outline.lit : toneMap.target);
			beginPass(outline.translucentColors, outline.translucentDepth);
		}
		drawPhase(core, Phase.Alpha, items, layout, depthView);
		drawPhase(core, Phase.Additive, items, layout, depthView);
		endPass();
	}
	renderer.outlineLitColors[0] = outline.lit.asColor(LoadAction.Load, SCREEN_CLEAR);
	renderer.outlineToneColors[0] = outline.lit.asColor(LoadAction.DontCare, SCREEN_CLEAR);
	drawTail(renderer, items, outline.translucentColors, renderer.outlineToneColors,
		hdr ? renderer.outlineLitColors : outline.translucentColors, outline.translucentDepth,
		outline.depth.asTexture());
	outline.prepare(core.context, renderer.outlineSettings, renderer.outlineBlend,
		depthZeroToOne(), renderer.sampler.asHandle());
	outline.drawMask(core);
	if (renderer.outlineSettings.pixelWidth != 2.0) { outline.drawWidth(core); }
	outline.drawMix(core, renderer.sceneColors);
}
