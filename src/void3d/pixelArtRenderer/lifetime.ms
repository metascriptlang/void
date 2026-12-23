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
import { Material, Phase, UniformBlock } from "../material";
import { RenderTarget, NO_DEPTH } from "../../gpu/target";
import {
	DrawContext,
	MaterialId,
	MaterialError,
	HandleError,
	addMaterial,
	releaseMaterial,
	reserveUniforms,
} from "../draw";
import { UniformError, fits } from "../uniformPool";
import { LowResView } from "../blit";
import { PaletteLut, PaletteError, DEFAULT_PALETTE_LEVELS, closePalette } from "../palette";
import { screenState } from "../screenFx";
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

const NO_VIEW: LowResView = { width: 0, height: 0, scale: 0, offsetX: 0.0, offsetY: 0.0 };

// create checked that the pool fits every block before the first was reserved.
function reserve(context: DrawContext, slot: int32, length: int32): UniformBlock {
	const reserved: Result<UniformBlock, UniformError> = reserveUniforms(context, slot, length);
	if (!reserved.ok) {
		console.log(`void3d: PixelArtRenderer.create could not reserve block ${slot} that it ` +
			"checked fits");
		unreachable;
	}
	return reserved.value;
}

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

function make(
	context: DrawContext,
	settings: PixelArtSettings,
	look: PixelArtLook,
	hdr: boolean,
	stencil: boolean,
): Result<PixelArtRenderer, PixelArtError> {
	if (!look.fog.hasValidRange()) { return Result.err(PixelArtError.FogRange); }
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
	if (!context.uniforms.fits(blocks).ok) {
		return Result.err(PixelArtError.UniformPoolFull);
	}
	const palette: Result<PaletteLut, PaletteError> = PaletteLut.withLevels(DEFAULT_PALETTE_LEVELS);
	if (!palette.ok) {
		return Result.err(PixelArtError.PaletteLevels);
	}
	const core: Result<Renderer, RendererError> =
		Renderer.createDrawing(context, Preset.PixelArt);
	if (!core.ok) {
		return Result.err(PixelArtError.UniformPoolFull);
	}
	const postBlock: UniformBlock = reserve(context, POST_UNIFORM_SLOT, POST_UNIFORM_LENGTH);
	const blitBlock: UniformBlock = reserve(context, BLIT_UNIFORM_SLOT, BLIT_UNIFORM_LENGTH);
	const overBlock: UniformBlock = reserve(context, BLIT_UNIFORM_SLOT, BLIT_UNIFORM_LENGTH);
	const postMaterial: Material = {
		...Material.keyed(ProgramKey.of(Program.Post).withPreset(Preset.PixelArt), screenState(),
			Phase.Opaque),
		uniforms: postBlock,
	};
	const blitMaterial: Material = {
		...Material.keyed(ProgramKey.of(Program.Blit).withPreset(Preset.PixelArt), screenState(),
			Phase.Opaque),
		uniforms: blitBlock,
	};
	const overMaterial: Material = {
		...blitMaterial,
		pass: screenState().withBlendMode(BlendMode.AlphaAdd),
		uniforms: overBlock,
	};
	const over: Result<MaterialId, MaterialError> = addMaterial(context, overMaterial);
	const post: Result<MaterialId, MaterialError> = addMaterial(context, postMaterial);
	const blit: Result<MaterialId, MaterialError> = addMaterial(context, blitMaterial);
	if (!post.ok || !blit.ok || !over.ok) { unreachable; }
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
		sampler: { filter: FilterMode.Nearest, wrap: Wrap.Clamp, handle: 0 },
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
		postMaterial: post.value,
		blitMaterial: blit.value,
		overMaterial: over.value,
		view: NO_VIEW,
		closed: false,
	};
	made.core.linearOutput = hdr;
	made.core.depthStencil = stencil;
	return Result.ok(made);
}

export function closePixelArt(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("closePixelArt"); }
	if (passState() != PassState.None) {
		console.log("void3d: closePixelArt with a pass open; endPass ends it");
		unreachable;
	}
	renderer.colorTarget.close();
	renderer.normalTarget.close();
	renderer.coverageTarget.close();
	renderer.depthTarget.close();
	renderer.postTarget.close();
	renderer.overTarget.close();
	renderer.sampler = renderer.sampler.released();
	const context: DrawContext = renderer.core.context;
	const post: Result<int32, HandleError> = releaseMaterial(context, renderer.postMaterial);
	const blit: Result<int32, HandleError> = releaseMaterial(context, renderer.blitMaterial);
	const over: Result<int32, HandleError> = releaseMaterial(context, renderer.overMaterial);
	if (!post.ok || !blit.ok || !over.ok) {
		console.log("void3d: closePixelArt found a screen material already released");
		unreachable;
	}
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) { toneMap.close(context, "closePixelArt"); }
	if (!renderer.palette.isClosed()) { closePalette(renderer.palette); }
	if (!renderer.core.isClosed()) { closeRenderer(renderer.core); }
	renderer.closed = true;
}
