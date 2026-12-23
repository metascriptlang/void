import { Mat4 } from "../../math/math3d";
import {
	LoadAction,
	StoreAction,
	endPass,
	commit,
	contextGeneration,
	depthZeroToOne,
	originTopLeft,
	viewAlive,
} from "../../gpu/door";
import { Phase } from "../material";
import { RenderTarget, Sampler, beginScreenPass } from "../../gpu/target";
import { DrawContext, DrawItem, MaterialId, closePrecompile, openPrecompile } from "../draw";
import { writeSkyParams } from "../sky";
import { Environment } from "../environment";
import { ForwardOutlinePass } from "../forwardOutline";
import { ToneMapPass, linearBackground, toneMappedBackground } from "../toneMap";
import {
	Renderer,
	RendererError,
	beginFrame,
	closePrepare,
	releasePrepared,
	drawShadowPass,
	exposureMultiplier,
	pickMeshLods,
	keepPrepared,
} from "../renderer";
import { CameraView } from "../camera";
import { SceneDepth, depthCamera, noSceneDepth } from "../../particles/sceneDepth";
import { ItemCulls } from "../itemCull";
import {
	STEP_PICK_LODS,
	STEP_SHADOW_PASS,
	STEP_BEGIN_FRAME,
	stepClock,
	endStep,
} from "../frameSteps";
import {
	ForwardRenderer,
	ForwardError,
	FAR_DEPTH,
	SCREEN_CLEAR,
	fromCore,
	stopOnClosed,
} from "./state";
import { drawSceneLists, looksThrough } from "./scenePasses";
import { drawToScreen } from "./toScreen";
import { outlinePhases, drawOutlined } from "./outlined";
import { drawTail } from "./tail";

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
