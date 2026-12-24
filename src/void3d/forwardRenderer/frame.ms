import { Mat4 } from "../../math/math3d";
import {
	LoadAction,
	StoreAction,
	endPass,
	commit,
} from "../../gpu/door";
import { stop } from "../stop";
import { Phase } from "../material";
import { RenderTarget, Sampler, beginScreenPass } from "../../gpu/target";
import { DrawContext, DrawItem, closePrecompile, openPrecompile } from "../draw";
import { writeSkyParams } from "../sky";
import { Environment } from "../environment";
import "../bloom";
import { FxaaPass } from "../fxaa";
import { AmbientOcclusion } from "../ambientOcclusion";
import { FrameReflections } from "../reflectionHook";
import { Program, ProgramError } from "../gpu3d";
import { EffectStep, isOwnPass, readsDepth } from "../screenEffect";
import { ForwardOutlinePass } from "../forwardOutline";
import { ToneMapPass, linearBackground, shownBackground } from "../toneMap";
import {
	Renderer,
	RendererError,
	beginFrame,
	castError,
	closePrepare,
	releasePrepared,
	drawShadowPass,
	pickMeshLods,
	keepPrepared,
} from "../renderer";
import { cameraViewFits, isAllocatedAt, screenRefusal } from "../screenPass";
import { depthCamera } from "../../particles/sceneDepth";
import { ItemCulls } from "../itemCull";
import { CameraView } from "../camera";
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
	effectsAt,
	shownPasses,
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
	const fxaa: FxaaPass | null = renderer.fxaa;
	if (fxaa !== null) { fxaa.adoptContext(); }
	const occlusion: AmbientOcclusion | null = renderer.ambientOcclusion;
	if (occlusion !== null) { occlusion.adoptContext(); }
}

function resizeTargets(renderer: ForwardRenderer, width: int32, height: int32): void {
	if (renderer.colorTarget.isAllocatedAt(width, height)) {
		if (renderer.sceneDepth.reversed != renderer.depthTarget.reversed) { attachDepth(renderer); }
		return;
	}
	renderer.colorTarget.resize(width, height);
	renderer.depthTarget.resize(width, height);
	renderer.targetEpoch = renderer.targetEpoch + 1;
	renderer.sceneColors[0] = renderer.colorTarget.asColor(LoadAction.Clear, renderer.background);
	attachDepth(renderer);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) { return; }
	toneMap.target.resize(width, height);
	renderer.hdrColors[0] =
		toneMap.target.asColor(LoadAction.Clear, linearBackground(renderer.background));
}

function attachDepth(renderer: ForwardRenderer): void {
	renderer.sceneDepth =
		renderer.depthTarget.asDepth(
			LoadAction.Clear, FAR_DEPTH, StoreAction.DontCare,
			renderer.core.depthStencil ? 0 : null,
		);
	renderer.toneDepth =
		renderer.depthTarget.asDepth(LoadAction.Load, FAR_DEPTH, StoreAction.Store);
	renderer.blendedDepth = renderer.toneDepth;
}

// Starts each colour in the target its passes leave for the one that reads it last.
function placeColours(renderer: ForwardRenderer, outlined: boolean): void {
	const target: RenderTarget = renderer.colorTarget;
	const spare: RenderTarget = renderer.spare;
	const passes: int32 = renderer.shownPasses(outlined);
	if (passes > 0) { spare.resize(target.width, target.height); }
	const first: RenderTarget = passes % 2 == 0 ? target : spare;
	renderer.shown.at = first;
	renderer.shown.other = passes % 2 == 0 ? spare : target;
	if (renderer.sceneColors[0].view != first.attachment) {
		renderer.sceneColors[0] = first.asColor(LoadAction.Clear, renderer.background);
	}
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) { return; }
	renderer.hdr.at = toneMap.target;
	renderer.hdr.other = renderer.hdrSpare;
	if (renderer.effectsAt(EffectStep.BeforeToneMap) > 0) {
		renderer.hdrSpare.resize(target.width, target.height);
	}
}

function requireOutlineState(renderer: ForwardRenderer): void {
	if (!Number.isFinite(renderer.outlineBlend) ||
		renderer.outlineBlend < 0.0 || renderer.outlineBlend > 1.0) {
		stop("prepareFrame needs a finite outlineBlend in [0,1]; setOutlineBlend validates it");
	}
	if (renderer.outlineBlend > 0.0 &&
		(renderer.outline === null || !renderer.outlineSettings.valid())) {
		stop("prepareFrame needs outline holders and valid outlineSettings; " +
			"setOutlineBlend and setOutlineSettings validate them");
	}
}

function screensRefusal(
	renderer: ForwardRenderer,
	outline: ForwardOutlinePass | null,
): RendererError | null {
	const context: DrawContext = renderer.core.context;
	const copies: RendererError | null = context.screenRefusal(renderer.copyMaterial) ??
		context.screenRefusal(renderer.overMaterial);
	if (copies !== null) { return copies; }
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const toned: RendererError | null = toneMap === null ? null : toneMap.refusal(context);
	if (toned !== null) { return toned; }
	const fxaa: FxaaPass | null = renderer.fxaa;
	const smoothed: RendererError | null =
		fxaa === null ? null : context.screenRefusal(fxaa.material);
	if (smoothed !== null) { return smoothed; }
	return outline === null ? null : outline.refusal(context);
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
	requireOutlineState(renderer);
	renderer.core.openPrepare();
	if (width <= 0 || height <= 0) { return Result.err(ForwardError.TargetSize); }
	const outline: ForwardOutlinePass | null =
		renderer.outlineBlend > 0.0 ? renderer.outline : null;
	const refused: RendererError | null = screensRefusal(renderer, outline);
	if (refused !== null) { return Result.err(fromCore(refused)); }
	if (outline !== null) {
		const phases: ForwardError | null = outlinePhases(renderer.core.context, items);
		if (phases !== null) { return Result.err(phases); }
	}
	if (renderer.core.reversedDepth) { stopOnStandardDepth(renderer.core.context, outline, items); }
	if (renderer.sky.shows() && renderer.core.environment === null) {
		return Result.err(ForwardError.SkyWithoutEnvironment);
	}
	const occlusion: AmbientOcclusion | null = renderer.ambientOcclusion;
	if (occlusion !== null) {
		const drawable = occlusion.resolvePrograms(renderer.core.context, items);
		if (!drawable.ok) { return Result.err(fromCore(castError(drawable.error))); }
	}
	const reflections: FrameReflections | null = renderer.reflections;
	if (reflections !== null) {
		const undrawn: ProgramError | null = reflections.refusal(renderer.core, items);
		if (undrawn !== null) { return Result.err(ForwardError.ProgramNotDrawn); }
	}
	renderer.core.occluded = occlusion !== null;
	renderer.core.reflected = reflections !== null;
	renderer.core.normalMrt = outline !== null;
	if (!renderer.core.cameraViewFits(width, height)) {
		return Result.err(ForwardError.ClusterViewSize);
	}
	const _begun = try beginScene(renderer, items, camera, lights, culls);
	prepareTargets(renderer, camera, width, height, outline !== null);
	const shadowStart: float64 = stepClock();
	const _casters: int32 = drawShadowPass(renderer.core, items, camera, lights);
	const _shadowed: float64 = endStep(STEP_SHADOW_PASS, shadowStart);
	const view: CameraView | null = renderer.core.cameraView;
	if (occlusion !== null && view !== null) {
		renderer.core.occlusion = occlusion.draw(renderer.core, items, view, width, height);
	}
	drawFrame(renderer, outline, items, width, height);
	const fxaa: FxaaPass | null = renderer.fxaa;
	if (fxaa !== null) {
		if (fxaa.sampler.handle == 0) { fxaa.adoptContext(); }
		fxaa.draw(renderer.core, renderer.shown.at, renderer.colorTarget);
	}
	if (renderer.keepsSeen) {
		const depth: RenderTarget = outline !== null ? outline.depth : renderer.depthTarget;
		renderer.seen = {
			view: depth.asTexture(),
			camera: depthCamera(viewProjOf(camera), width, height, renderer.core.reversedDepth),
		};
	}
	closePrepare(renderer.core);
	return Result.ok((items.length as int32) - renderer.core.culledCount);
}

// The programs whose text still reads a depth that grows away from the eye.
// PENDING3D: reversed-depth-lines-and-outlines
function stopOnStandardDepth(
	context: DrawContext, outline: ForwardOutlinePass | null, items: Readonly<Span<DrawItem>>,
): void {
	if (outline !== null) { stop("a frame with setReverseDepth on draws no outline yet"); }
	for (const item of items) {
		if (!context.hasMaterial(item.material)) { continue; }
		const program: Program = context.materials[item.material.index].program.program;
		if (program == Program.Line || program == Program.Outline) {
			stop(`a frame with setReverseDepth on draws no ${program.toString()} material yet`);
		}
	}
}

function beginScene(
	renderer: ForwardRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	culls: ItemCulls | null,
): Result<void, ForwardError> {
	const pickStart: float64 = stepClock();
	const picked: Result<void, RendererError> = pickMeshLods(renderer.core, items, camera, culls);
	const _picked: float64 = endStep(STEP_PICK_LODS, pickStart);
	if (!picked.ok) { return Result.err(fromCore(picked.error)); }
	const beginStart: float64 = stepClock();
	const began: Result<boolean, RendererError> =
		beginFrame(renderer.core, items, camera, lights, culls);
	const _begun: float64 = endStep(STEP_BEGIN_FRAME, beginStart);
	if (!began.ok) { return Result.err(fromCore(began.error)); }
	if (began.value) { adoptContext(renderer); }
	return Result.ok(null);
}

function prepareTargets(
	renderer: ForwardRenderer,
	camera: Readonly<Span<float32>>,
	width: int32,
	height: int32,
	outlined: boolean,
): void {
	resizeTargets(renderer, width, height);
	placeColours(renderer, outlined);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) {
		renderer.sceneColors[0].clear = shownBackground(renderer.core, renderer.background);
	} else {
		renderer.hdrColors[0].clear = linearBackground(renderer.background);
	}
	const environment: Environment | null = renderer.core.environment;
	if (renderer.sky.shows() && environment !== null) {
		writeSkyParams(renderer.sky, environment, camera, renderer.core.frameValues,
			renderer.core.reversedDepth);
	}
	const context: DrawContext = renderer.core.context;
	context.materials[renderer.copyMaterial.index].texture0 = renderer.colorTarget.asTexture();
	context.materials[renderer.copyMaterial.index].sampler0 = renderer.sampler.asHandle();
	context.materials[renderer.overMaterial.index].texture0 = renderer.colorTarget.asTexture();
	context.materials[renderer.overMaterial.index].sampler0 = renderer.sampler.asHandle();
	if (toneMap !== null) { toneMap.prepare(renderer.core, renderer.sampler.asHandle()); }
}

function effectsReadDepth(renderer: ForwardRenderer): boolean {
	for (let i = 0; i < renderer.effects.length; i++) {
		if (!renderer.effects[i].isOwnPass() && readsDepth(renderer.effects[i].program)) { return true; }
	}
	return false;
}

function drawFrame(
	renderer: ForwardRenderer,
	outline: ForwardOutlinePass | null,
	items: Readonly<Span<DrawItem>>,
	width: int32,
	height: int32,
): void {
	const core: Renderer = renderer.core;
	const lookedThrough: boolean = outline === null && looksThrough(core, items);
	const keepsDepth: boolean = renderer.keepsSeen || renderer.reflections !== null ||
		effectsReadDepth(renderer) || core.phaseCount(Phase.Decal) +
		core.phaseCount(Phase.DecalAfterToneMap) + core.phaseCount(Phase.BeforeToneMap) +
		core.phaseCount(Phase.AfterToneMap) + core.phaseCount(Phase.Overlay) > 0;
	renderer.sceneDepth.store = keepsDepth || core.softParticles || lookedThrough ?
		StoreAction.Store : StoreAction.DontCare;
	renderer.blendedDepth.store = keepsDepth ? StoreAction.Store : StoreAction.DontCare;
	if (outline !== null) {
		drawOutlined(renderer, outline, items, width, height);
		return;
	}
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) {
		drawSceneLists(renderer, items, renderer.sceneColors,
			lookedThrough ? renderer.shown.at : null);
	} else {
		drawSceneLists(renderer, items, renderer.hdrColors, lookedThrough ? toneMap.target : null);
	}
	drawTail(renderer, items, renderer.toneDepth, renderer.depthTarget.asTexture(), null);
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
	return renderer.colorTarget.isAllocatedAt(width, height) && keepPrepared(renderer.core);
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
// until it answers 0, then shows the scene with nothing left to build. `culls` as prepareFrame's:
// a shown frame given rows draws with other programs than one without.
export function precompileFrame(
	renderer: ForwardRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	width: int32,
	height: int32,
	budgetMs: float64,
	culls: ItemCulls | null = null,
): Result<int32, ForwardError> {
	openPrecompile(budgetMs);
	const frame: Result<int32, ForwardError> =
		prepareFrame(renderer, items, camera, lights, width, height, culls);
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
