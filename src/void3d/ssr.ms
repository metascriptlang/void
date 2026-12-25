// Heaps' h3d.pass.SSR (@61ac399b) over a forward frame's lit colour: a pyramid of the nearest
// depths, one ray a pixel through it, the reflections blurred into their own levels, and the level
// each surface's roughness asks for drawn over the frame. docs/VOID3D.md "Screen-space
// reflections".
import {
	LoadAction,
	PixelFormat,
	contextGeneration,
	endPass,
	formatRenderable,
	programLayout,
} from "../gpu/door";
import { mipSide } from "../gpu/doorGpu.ms";
import {
	BINDING_LENGTH,
	BINDING_SAMPLER,
	BINDING_VERTEX_BUFFER,
	BINDING_VIEW,
	applyBindings,
	applyPipeline,
	applyUniforms,
	draw as drawVertices,
} from "../gpu/draw";
import { devicePipelines, pipelineFor } from "../gpu/pipeline";
import { BlendMode, RenderState } from "../gpu/state";
import {
	ColorAttachment,
	DepthAttachment,
	NO_DEPTH,
	RenderTarget,
	beginPass,
	layoutOf,
} from "../gpu/target";
import { Mat4, dot, writeTo } from "../math/math3d";
import { shaderProgram } from "../shader/program";
import { uniformSize } from "../shader/uniform";
import { stop } from "./stop";
import { CameraView } from "./camera";
import { DrawContext, DrawItem, levelSampler, linearClampSampler } from "./draw";
import { ForwardRenderer } from "./forwardRenderer";
import { ProgramError } from "./gpu3d";
import { LevelViews } from "./levelViews";
import { MirrorSurfaces, refusal } from "./mirrorSurfaces";
import { fullscreenVs } from "./post3d";
import {
	SsrBlurParams,
	SsrLevelParams,
	SsrParams,
	ssrBlurFs,
	ssrDepthFs,
	ssrNearestFs,
	ssrResolveFs,
	ssrTraceFs,
} from "./post3d/ssr";
import { Renderer } from "./renderer";
import { FrameColours, keptColors } from "./screenEffect";
import { screenState } from "./screenFx";
import { NO_CLEAR } from "./screenPass";
import { BufferId, ImageViewId, NO_SAMPLER, NO_VIEW, SamplerId } from "../gpu/handles";

shaderProgram(ssrDepthProgram, fullscreenVs, ssrDepthFs);
shaderProgram(ssrNearestProgram, fullscreenVs, ssrNearestFs);
shaderProgram(ssrTraceProgram, fullscreenVs, ssrTraceFs);
shaderProgram(ssrBlurProgram, fullscreenVs, ssrBlurFs);
shaderProgram(ssrResolveProgram, fullscreenVs, ssrResolveFs);

// h3d.pass.SSR's fields, without its debug drawing.
export struct SsrSettings {
	stepCount: int32;
	// How the reflection fades in and out with the ray's length on the frame; 0 leaves it whole.
	fadeInExponent: float32;
	fadeOutExponent: float32;
	// In world units: how far behind a surface a ray still meets it, and how that grows with the
	// distance.
	depthTolerance: float32;
	distanceBias: float32;
	distancePowerBias: float32;
	// The part of the frame's two sides over which a reflection fades out toward the edge.
	marginSize: float32;
}

export function defaults(this typeof SsrSettings): SsrSettings {
	return {
		stepCount: 64,
		fadeInExponent: 0.2,
		fadeOutExponent: 2.0,
		depthTolerance: 0.5,
		distanceBias: 0.0,
		distancePowerBias: 1.0,
		marginSize: 0.1,
	};
}

function measure(value: float32): boolean {
	return Number.isFinite(value) && value >= 0.0;
}

export function valid(this settings: SsrSettings): boolean {
	return (
		settings.stepCount >= 1 &&
		measure(settings.fadeInExponent) &&
		measure(settings.fadeOutExponent) &&
		measure(settings.depthTolerance) &&
		measure(settings.distanceBias) &&
		measure(settings.distancePowerBias) &&
		measure(settings.marginSize) &&
		settings.marginSize <= 1.0
	);
}

export const SSR_VIEW_PROJ: int32 = 0;
export const SSR_INVERSE_VIEW_PROJ: int32 = 16;
export const SSR_VIEW_DEPTH: int32 = 32;
export const SSR_EYE: int32 = 36;
export const SSR_SIZE: int32 = 40;
export const SSR_MARCH: int32 = 44;
export const SSR_HIT: int32 = 48;
export const SSR_UNIFORM_LENGTH: int32 = uniformSize<SsrParams>() / 4;

export function writeSsrBlock(
	settings: SsrSettings,
	view: CameraView,
	width: int32,
	height: int32,
	levels: int32,
	out: Span<float32>,
): void {
	const m: Mat4 = view.viewProj;
	m.writeTo(out, SSR_VIEW_PROJ);
	view.inverseViewProj.writeTo(out, SSR_INVERSE_VIEW_PROJ);
	const forward = view.basis.forward;
	out[SSR_VIEW_DEPTH] = forward.x;
	out[SSR_VIEW_DEPTH + 1] = forward.y;
	out[SSR_VIEW_DEPTH + 2] = forward.z;
	out[SSR_VIEW_DEPTH + 3] = -forward.dot(view.eye);
	out[SSR_EYE] = view.eye.x;
	out[SSR_EYE + 1] = view.eye.y;
	out[SSR_EYE + 2] = view.eye.z;
	out[SSR_EYE + 3] = m.m14 == 0.0 && m.m24 == 0.0 && m.m34 == 0.0 ? 1.0 : 0.0;
	out[SSR_SIZE] = width as float32;
	out[SSR_SIZE + 1] = height as float32;
	out[SSR_SIZE + 2] = levels as float32;
	out[SSR_SIZE + 3] = 0.0;
	out[SSR_MARCH] = settings.stepCount as float32;
	out[SSR_MARCH + 1] = settings.fadeInExponent;
	out[SSR_MARCH + 2] = settings.fadeOutExponent;
	out[SSR_MARCH + 3] = settings.marginSize;
	out[SSR_HIT] = settings.depthTolerance;
	out[SSR_HIT + 1] = settings.distanceBias;
	out[SSR_HIT + 2] = settings.distancePowerBias;
	out[SSR_HIT + 3] = 0.0;
}

export interface SsrPass {
	settings: SsrSettings;
	surfaces: MirrorSurfaces;
	nearest: RenderTarget;
	nearestLevels: LevelViews;
	reflections: RenderTarget;
	reflectionLevels: LevelViews;
	levels: RenderTarget;
	one: Vec<ColorAttachment>;
	traced: Vec<ColorAttachment>;
	bindings: Vec<uint32>;
	values: Vec<float32>;
	level: Vec<float32>;
	blur: Vec<float32>;
}

// No GPU object is made here.
export function reserve(this typeof SsrPass, settings: SsrSettings): SsrPass {
	return {
		settings: settings,
		surfaces: MirrorSurfaces.reserve(),
		nearest: RenderTarget.unallocated(PixelFormat.R32f, true, true),
		nearestLevels: LevelViews.none(),
		reflections: RenderTarget.unallocated(PixelFormat.Rgba16f, true, true),
		reflectionLevels: LevelViews.none(),
		levels: RenderTarget.unallocated(PixelFormat.R8, true),
		one: new Array(1),
		traced: new Array(2),
		bindings: new Array(BINDING_LENGTH),
		values: new Array(SSR_UNIFORM_LENGTH),
		level: new Array(uniformSize<SsrLevelParams>() / 4),
		blur: new Array(uniformSize<SsrBlurParams>() / 4),
	};
}

function drawLevel(
	pass: SsrPass,
	program: int32,
	colors: Readonly<Span<ColorAttachment>>,
	values: Readonly<Span<float32>>,
	triangle: BufferId,
	state: RenderState,
	name: string,
): void {
	beginPass(colors, NO_DEPTH, name);
	applyPipeline(
		pipelineFor(
			devicePipelines(),
			program,
			programLayout(program),
			false,
			state,
			layoutOf(colors, NO_DEPTH),
		),
	);
	pass.bindings[BINDING_VERTEX_BUFFER] = triangle;
	applyBindings(pass.bindings);
	applyUniforms(0, values);
	drawVertices(0, 3, 1);
	endPass();
}

function bind(pass: SsrPass, at: int32, view: ImageViewId, sampler: SamplerId): void {
	pass.bindings[BINDING_VIEW + at] = view;
	pass.bindings[BINDING_SAMPLER + at] = sampler;
}

function into(pass: SsrPass, view: ImageViewId, format: PixelFormat): void {
	pass.one[0] = {
		view: view,
		format: format,
		load: LoadAction.DontCare,
		clear: NO_CLEAR,
		generation: contextGeneration(),
	};
}

// The pyramid holds a depth that grows away from the eye, whichever way the scene's runs.
function drawNearest(
	pass: SsrPass, depthView: ImageViewId, reversedDepth: boolean, triangle: BufferId,
): void {
	pass.level[2] = reversedDepth ? 1.0 : 0.0;
	pass.level[3] = reversedDepth ? -1.0 : 1.0;
	const target: RenderTarget = pass.nearest;
	const views: Vec<ImageViewId> = pass.nearestLevels.views;
	for (let level = 0; level < views.length; level++) {
		const above: int32 = level > 0 ? level - 1 : 0;
		pass.level[0] = mipSide(target.width, above) as float32;
		pass.level[1] = mipSide(target.height, above) as float32;
		bind(pass, 0, level > 0 ? views[above] : depthView, NO_SAMPLER);
		into(pass, views[level], target.format);
		drawLevel(
			pass,
			level > 0 ? ssrNearestProgram : ssrDepthProgram,
			pass.one,
			pass.level,
			triangle,
			screenState(),
			"nearest depths",
		);
	}
}

function drawBlurs(pass: SsrPass, sampler: SamplerId, triangle: BufferId): void {
	const target: RenderTarget = pass.reflections;
	const views: Vec<ImageViewId> = pass.reflectionLevels.views;
	for (let level = 1; level < views.length; level++) {
		pass.blur[0] = 1.0 / (mipSide(target.width, level - 1) as float32);
		pass.blur[1] = 1.0 / (mipSide(target.height, level - 1) as float32);
		pass.blur[2] = 1.0 / (mipSide(target.width, level) as float32);
		pass.blur[3] = 1.0 / (mipSide(target.height, level) as float32);
		pass.blur[4] = level as float32;
		bind(pass, 0, views[level - 1], sampler);
		into(pass, views[level], target.format);
		drawLevel(
			pass,
			ssrBlurProgram,
			pass.one,
			pass.blur,
			triangle,
			screenState(),
			"reflection blur",
		);
	}
}

// SSR.apply: what `frame` holds, reflected in the smooth surfaces of the opaque list and drawn over
// it.
export function draw(
	this pass: SsrPass,
	core: Renderer,
	items: Readonly<Span<DrawItem>>,
	frame: FrameColours,
	depth: DepthAttachment,
	depthView: ImageViewId,
	triangle: BufferId,
): void {
	const context: DrawContext = core.context;
	const view: CameraView | null = core.cameraView;
	if (view === null) {
		return;
	}
	const width: int32 = frame.at.width;
	const height: int32 = frame.at.height;
	pass.surfaces.draw(core, items, depth, width, height);
	if (pass.surfaces.order.length == 0) {
		return;
	}
	pass.nearest.resize(width, height);
	pass.nearestLevels.follow(pass.nearest);
	pass.reflections.resize(width, height);
	pass.reflectionLevels.follow(pass.reflections);
	pass.levels.resize(width, height);
	const smooth: SamplerId = context.linearClampSampler();
	drawNearest(pass, depthView, depth.reversed, triangle);

	writeSsrBlock(
		pass.settings,
		view,
		width,
		height,
		pass.nearestLevels.views.length as int32,
		pass.values,
	);
	bind(pass, 0, pass.nearest.asTexture(), NO_SAMPLER);
	bind(pass, 1, pass.surfaces.target.asTexture(), NO_SAMPLER);
	bind(pass, 2, frame.at.asTexture(), smooth);
	pass.traced[0] = pass.reflections.asColor(LoadAction.DontCare, NO_CLEAR);
	pass.traced[1] = pass.levels.asColor(LoadAction.DontCare, NO_CLEAR);
	drawLevel(
		pass,
		ssrTraceProgram,
		pass.traced,
		pass.values,
		triangle,
		screenState(),
		"reflections",
	);
	bind(pass, 1, NO_VIEW, NO_SAMPLER);
	bind(pass, 2, NO_VIEW, NO_SAMPLER);
	drawBlurs(pass, smooth, triangle);

	pass.level[0] = width as float32;
	pass.level[1] = height as float32;
	bind(pass, 0, pass.reflections.asTexture(), context.levelSampler());
	bind(pass, 1, pass.levels.asTexture(), NO_SAMPLER);
	drawLevel(
		pass,
		ssrResolveProgram,
		frame.keptColors(),
		pass.level,
		triangle,
		screenState().withBlendMode(BlendMode.AlphaAdd),
		"reflections over the frame",
	);
	bind(pass, 1, NO_VIEW, NO_SAMPLER);
}

export function close(this pass: SsrPass): void {
	pass.surfaces.close();
	pass.nearestLevels.drop();
	pass.reflectionLevels.drop();
	pass.nearest.close();
	pass.reflections.close();
	pass.levels.close();
}

function stopOnSettings(settings: SsrSettings): void {
	stop(
		`setSsr with ${settings.stepCount} steps, a tolerance of ` +
			`${settings.depthTolerance} and a margin of ${settings.marginSize}; the steps are 1 or ` +
			"more, the margin at most 1 and every value finite and not negative",
	);
}

// h3d.pass.SSR on an HDR preset: the lit frame mirrored in its own opaque pbr surfaces, whole below
// a roughness of 0.5 and gone at 0.7; null turns it off, as made. A smooth surface shows the
// reflection in place of its own colour, as Heaps', so raise the roughness of one that should not
// mirror. Only what the frame shows can be reflected. A frame with it on draws its smooth surfaces
// once more and needs the camera view of setCameraView (ForwardError.ClusterViewUnset). False, and nothing is reflected, on a device that
// cannot render R32f.
export function setSsr(renderer: ForwardRenderer, settings: SsrSettings | null): boolean {
	if (renderer.isClosed()) { stop("setSsr on a forward preset that was closed"); }
	const before = renderer.reflections;
	if (before !== null) {
		before.close();
	}
	renderer.reflections = null;
	renderer.core.changed = true;
	if (settings === null) {
		return true;
	}
	if (!settings.valid()) {
		stopOnSettings(settings);
	}
	if (renderer.toneMap === null) {
		stop("setSsr reflects the linear colour, which needs createHdr");
	}
	if (!formatRenderable(PixelFormat.R32f)) {
		return false;
	}
	const pass: SsrPass = SsrPass.reserve(settings);
	renderer.reflections = {
		refusal: (core: Renderer, items: Readonly<Span<DrawItem>>): ProgramError | null =>
			refusal(core.context, items),
		draw: (
			core: Renderer,
			items: Readonly<Span<DrawItem>>,
			frame: FrameColours,
			depth: DepthAttachment,
			depthView: ImageViewId,
			triangle: BufferId,
		): void => pass.draw(core, items, frame, depth, depthView, triangle),
		close: (): void => pass.close(),
	};
	return true;
}
