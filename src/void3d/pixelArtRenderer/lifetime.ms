import { registerStockGroup, registerStockRows } from "../stockRows";
import { stop } from "../stop";
import {
	Program,
	ProgramKey,
	Preset,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
	FRAME_UNIFORM_LENGTH,
} from "../gpu3d";
import { PixelFormat, PassState, passState, formatRenderable } from "../../gpu/door";
import { BlendMode, FilterMode, Wrap } from "../../gpu/state";
import { UniformBlock } from "../material";
import { RenderTarget, NO_DEPTH } from "../../gpu/target";
import { DrawContext, MaterialId } from "../draw";
import { fits } from "../uniformPool";
import { LowResView } from "../blit";
import { PaletteLut, PaletteError, DEFAULT_PALETTE_LEVELS, closePalette } from "../palette";
import {
	screenState,
	addScreenProgram,
	releaseScreenMaterial,
	reserveScreenUniforms,
} from "../screenFx";
import { ToneMapPass, TONE_MAP_PASS_BLOCKS } from "../toneMap";
import { Renderer, RendererError, closeRenderer, sceneDepthFormat } from "../renderer";
import {
	POST_UNIFORM_SLOT,
	POST_UNIFORM_LENGTH,
	BLIT_UNIFORM_SLOT,
	BLIT_UNIFORM_LENGTH,
	PixelArtError,
	PixelArtRenderer,
	stopOnClosed,
} from "./state";
import { PixelArtSettings, planStages } from "./settings";
import { PixelArtLook, hasValidRange } from "./look";
import { NO_SAMPLER } from "../../gpu/handles";

const NO_LOW_RES_VIEW: LowResView = { width: 0, height: 0, scale: 0, offsetX: 0.0, offsetY: 0.0 };

// Creates the core, reserves the post and blit blocks and adds their materials to `context`.
// No GPU object is made here: the first prepareFrame makes them.
export function create(
	this typeof PixelArtRenderer,
	context: DrawContext,
	settings: PixelArtSettings,
	look: PixelArtLook,
	stencil: boolean = false,
): Result<PixelArtRenderer, PixelArtError> {
	context.requireOpen("PixelArtRenderer.create");
	return make(context, settings, look, false, stencil);
}

// The same, drawing the scene into an Rgba16f target tone mapped into `colorTarget` before the
// post pass, as ForwardRenderer.createHdr; `context` needs PIXEL_ART_HDR_UNIFORM_LENGTH floats.
export function createHdr(
	this typeof PixelArtRenderer,
	context: DrawContext,
	settings: PixelArtSettings,
	look: PixelArtLook,
	stencil: boolean = false,
): Result<PixelArtRenderer, PixelArtError> {
	context.requireOpen("PixelArtRenderer.createHdr");
	return PixelArtRenderer.createHdrWhere(
		context, settings, look, formatRenderable(PixelFormat.Rgba16f), stencil,
	);
}

// createHdr with the device's answer given: a test gives its own.
export function createHdrWhere(
	this typeof PixelArtRenderer,
	context: DrawContext,
	settings: PixelArtSettings,
	look: PixelArtLook,
	rgba16fRenderable: boolean,
	stencil: boolean = false,
): Result<PixelArtRenderer, PixelArtError> {
	context.requireOpen("PixelArtRenderer.createHdrWhere");
	if (!rgba16fRenderable) {
		return Result.err(PixelArtError.HdrUnsupported);
	}
	return make(context, settings, look, true, stencil);
}

const MAKE: string = "PixelArtRenderer.create";

function blocksFit(context: DrawContext, hdr: boolean): boolean {
	let blocks: Vec<int32> = [
		VERTEX_UNIFORM_LENGTH,
		LIGHT_UNIFORM_LENGTH,
		FRAME_UNIFORM_LENGTH,
		FRAME_UNIFORM_LENGTH,
		POST_UNIFORM_LENGTH,
		BLIT_UNIFORM_LENGTH,
		BLIT_UNIFORM_LENGTH,
	];
	if (hdr) {
		for (const length of TONE_MAP_PASS_BLOCKS) { blocks.push(length); }
	}
	return context.uniforms.fits(blocks).ok;
}

function make(
	context: DrawContext,
	settings: PixelArtSettings,
	look: PixelArtLook,
	hdr: boolean,
	stencil: boolean,
): Result<PixelArtRenderer, PixelArtError> {
	if (!look.fog.hasValidRange()) { return Result.err(PixelArtError.FogRange); }
	if (!blocksFit(context, hdr)) { return Result.err(PixelArtError.UniformPoolFull); }
	const palette: Result<PaletteLut, PaletteError> = PaletteLut.withLevels(DEFAULT_PALETTE_LEVELS);
	if (!palette.ok) { return Result.err(PixelArtError.PaletteLevels); }
	const core: Result<Renderer, RendererError> =
		Renderer.createDrawing(context, Preset.PixelArt);
	if (!core.ok) { return Result.err(PixelArtError.UniformPoolFull); }
	const postBlock: UniformBlock =
		reserveScreenUniforms(context, POST_UNIFORM_SLOT, POST_UNIFORM_LENGTH, MAKE);
	const blitBlock: UniformBlock =
		reserveScreenUniforms(context, BLIT_UNIFORM_SLOT, BLIT_UNIFORM_LENGTH, MAKE);
	const overBlock: UniformBlock =
		reserveScreenUniforms(context, BLIT_UNIFORM_SLOT, BLIT_UNIFORM_LENGTH, MAKE);
	registerStockRows(["pixelArtPost", "pixelArtBlit"]);
	// What a plain or particle material is drawn with by this renderer.
	registerStockGroup("*", "PIXEL_ART", "CUTOUT");
	const posted: ProgramKey = ProgramKey.of(Program.Post).withPreset(Preset.PixelArt);
	const blitted: ProgramKey = ProgramKey.of(Program.Blit).withPreset(Preset.PixelArt);
	const over: MaterialId = addScreenProgram(
		context, blitted, screenState().withBlendMode(BlendMode.AlphaAdd), overBlock, MAKE,
	);
	const post: MaterialId = addScreenProgram(context, posted, screenState(), postBlock, MAKE);
	const blit: MaterialId = addScreenProgram(context, blitted, screenState(), blitBlock, MAKE);
	const toneMap: ToneMapPass | null = hdr ? ToneMapPass.reserve(context) : null;
	const made: PixelArtRenderer = {
		core: core.value,
		settings: settings,
		look: look,
		stages: planStages(settings, hdr),
		colorTarget: RenderTarget.unallocated(PixelFormat.Rgba8, true),
		normalTarget: RenderTarget.unallocated(PixelFormat.Rgba8, true),
		coverageTarget: RenderTarget.unallocated(PixelFormat.Rgba8, true),
		depthTarget: RenderTarget.unallocated(sceneDepthFormat(stencil), true),
		postTarget: RenderTarget.unallocated(PixelFormat.Rgba8, true),
		overTarget: RenderTarget.unallocated(PixelFormat.Rgba8, true),
		sampler: { filter: FilterMode.Nearest, wrap: Wrap.Clamp, handle: NO_SAMPLER },
		palette: palette.value,
		sceneColors: new Array(3),
		sceneDepth: NO_DEPTH,
		translucentColors: new Array(1),
		translucentDepth: NO_DEPTH,
		postColors: new Array(2),
		toneMap: toneMap,
		toneMapColors: new Array(1),
		targetEpoch: 0,
		postBlock: postBlock,
		blitBlock: blitBlock,
		overBlock: overBlock,
		postValues: new Array(POST_UNIFORM_LENGTH),
		blitValues: new Array(BLIT_UNIFORM_LENGTH),
		postMaterial: post,
		blitMaterial: blit,
		overMaterial: over,
		view: NO_LOW_RES_VIEW,
		closed: false,
	};
	made.core.linearOutput = hdr;
	made.core.depthStencil = stencil;
	return Result.ok(made);
}

export function closePixelArt(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("closePixelArt"); }
	if (passState() != PassState.None) { stop("closePixelArt with a pass open; endPass ends it"); }
	renderer.colorTarget.close();
	renderer.normalTarget.close();
	renderer.coverageTarget.close();
	renderer.depthTarget.close();
	renderer.postTarget.close();
	renderer.overTarget.close();
	renderer.sampler = renderer.sampler.released();
	const context: DrawContext = renderer.core.context;
	releaseScreenMaterial(context, renderer.postMaterial, "closePixelArt", "its post material");
	releaseScreenMaterial(context, renderer.blitMaterial, "closePixelArt", "its blit material");
	releaseScreenMaterial(context, renderer.overMaterial, "closePixelArt", "its over material");
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) { toneMap.close(context, "closePixelArt"); }
	if (!renderer.palette.isClosed()) { closePalette(renderer.palette); }
	if (!renderer.core.isClosed()) { closeRenderer(renderer.core); }
	renderer.closed = true;
}
