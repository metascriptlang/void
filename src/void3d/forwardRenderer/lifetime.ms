import { registerStockRows } from "../stockRows";
import { Vec4 } from "../../math/math3d";
import { stop } from "../stop";
import {
	Program,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
	FRAME_UNIFORM_LENGTH,
} from "../gpu3d";
import { PixelFormat, formatRenderable, PassState, passState } from "../../gpu/door";
import { BlendMode, FilterMode, Wrap } from "../../gpu/state";
import { NO_UNIFORMS } from "../material";
import { RenderTarget, NO_DEPTH } from "../../gpu/target";
import { DrawContext, MaterialId } from "../draw";
import {
	ScaledCopy,
	screenState,
	addScreenMaterial,
	releaseScreenMaterial,
	closeScaledCopy,
} from "../screenFx";
import { SkyPass, closeSky } from "../sky";
import { FxaaPass } from "../fxaa";
import { AmbientOcclusion } from "../ambientOcclusion";
import { FrameReflections } from "../reflectionHook";
import { coloursBetween } from "../screenEffect";
import { ForwardOutlineSettings, ForwardOutlinePass } from "../forwardOutline";
import { ToneMapPass, TONE_MAP_PASS_BLOCKS } from "../toneMap";
import { Renderer, RendererError, closeRenderer, sceneDepthFormat } from "../renderer";
import { noSceneDepth } from "../../particles/sceneDepth";
import { DepthCopy, closeDepthCopy } from "../shadowCopy";
import { ForwardRenderer, ForwardError, fromCore, stopOnClosed } from "./state";
import { fits } from "../uniformPool";
import { NO_SAMPLER } from "../../gpu/handles";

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

const MAKE: string = "ForwardRenderer.create";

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
	registerStockRows(["copy"]);
	const copy: MaterialId =
		addScreenMaterial(context, Program.Copy, screenState(), NO_UNIFORMS, MAKE);
	const over: MaterialId = addScreenMaterial(
		context, Program.Copy, screenState().withBlendMode(BlendMode.AlphaAdd), NO_UNIFORMS, MAKE,
	);
	const toneMap: ToneMapPass | null = hdr ? ToneMapPass.reserve(context) : null;
	const colorTarget: RenderTarget = RenderTarget.unallocated(PixelFormat.Rgba8, true);
	const spare: RenderTarget = RenderTarget.unallocated(PixelFormat.Rgba8, true);
	const hdrSpare: RenderTarget = RenderTarget.unallocated(PixelFormat.Rgba16f, true);
	let made: ForwardRenderer = {
		core: core.value,
		background: background,
		colorTarget: colorTarget,
		depthTarget: RenderTarget.unallocated(sceneDepthFormat(stencil), true),
		sampler: { filter: FilterMode.Nearest, wrap: Wrap.Clamp, handle: NO_SAMPLER },
		linearSampler: { filter: FilterMode.Linear, wrap: Wrap.Clamp, handle: NO_SAMPLER },
		scaledCopy: ScaledCopy.empty(),
		sky: SkyPass.hidden(),
		sceneColors: new Array(1),
		sceneDepth: NO_DEPTH,
		toneDepth: NO_DEPTH,
		blendedDepth: NO_DEPTH,
		copyMaterial: copy,
		overMaterial: over,
		outlineBlend: 0.0,
		outlineSettings: ForwardOutlineSettings.defaults(),
		outline: null,
		softDepth: RenderTarget.unallocated(PixelFormat.Depth, true),
		softDepthCopy: DepthCopy.empty(),
		keepsSeen: false,
		seen: noSceneDepth(),
		toneMap: toneMap,
		hdrColors: new Array(1),
		fxaa: null,
		depthFirst: null,
		ambientOcclusion: null,
		reflections: null,
		effects: [],
		shown: coloursBetween(colorTarget, spare),
		hdr: coloursBetween(toneMap === null ? hdrSpare : toneMap.target, hdrSpare),
		spare: spare,
		hdrSpare: hdrSpare,
		targetEpoch: 0,
		closed: false,
	};
	made.core.linearOutput = hdr;
	made.core.depthStencil = stencil;
	return Result.ok(made);
}

export function closeForward(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("closeForward"); }
	if (passState() != PassState.None) { stop("closeForward with a pass open; endPass ends it"); }
	renderer.colorTarget.close();
	renderer.depthTarget.close();
	renderer.spare.close();
	renderer.hdrSpare.close();
	renderer.softDepth.close();
	closeDepthCopy(renderer.softDepthCopy);
	renderer.sampler = renderer.sampler.released();
	renderer.linearSampler = renderer.linearSampler.released();
	closeSky(renderer.sky);
	closeScaledCopy(renderer.scaledCopy);
	const outline: ForwardOutlinePass | null = renderer.outline;
	if (outline !== null) { outline.close(renderer.core.context); }
	const context: DrawContext = renderer.core.context;
	releaseScreenMaterial(context, renderer.copyMaterial, "closeForward", "its copy material");
	releaseScreenMaterial(context, renderer.overMaterial, "closeForward", "its over material");
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) { toneMap.close(context, "closeForward"); }
	const fxaa: FxaaPass | null = renderer.fxaa;
	if (fxaa !== null) { fxaa.close(context, "closeForward"); }
	const occlusion: AmbientOcclusion | null = renderer.ambientOcclusion;
	if (occlusion !== null) { occlusion.close(context, "closeForward"); }
	const reflections: FrameReflections | null = renderer.reflections;
	if (reflections !== null) { reflections.close(); }
	if (!renderer.core.isClosed()) { closeRenderer(renderer.core); }
	renderer.closed = true;
}
