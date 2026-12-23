import { Vec4 } from "../../math/math3d";
import {
	LoadAction,
	StoreAction,
	endPass,
	commit,
	contextGeneration,
	originTopLeft,
	depthZeroToOne,
} from "../../gpu/door";
import { RenderTarget, Sampler, beginScreenPass } from "../../gpu/target";
import { DrawContext, DrawItem, writeUniforms } from "../draw";
import { UniformError } from "../uniformPool";
import { LowResView, ViewError, lowResView } from "../blit";
import { PaletteError, fill, upload } from "../palette";
import { BloomSettings } from "../bloom";
import { ToneMapPass, toneMappedBackground } from "../toneMap";
import {
	Renderer,
	RendererError,
	beginFrame,
	closePrepare,
	releasePrepared,
	drawShadowPass,
	exposureMultiplier,
	pickMeshLods,
} from "../renderer";
import { CameraView } from "../camera";
import { Stage, DepthSource, PixelArtSettings, planStages, postReadsDepth } from "./settings";
import { PixelArtLook, hasValidRange, requireFogRange, OFF, flag, writePostParams } from "./look";
import { PixelArtError, PixelArtRenderer, sceneColor, fromCore, stopOnClosed } from "./state";
import { SCREEN_CLEAR, drawScene, drawPost, drawToneMap, drawToScreen } from "./passes";
import { phasesFitTargets, rampsHaveLevels, screenMaterialError } from "./fits";

// Where nothing is drawn: a normal facing up, at the far plane (1 in the packed alpha).
const NORMAL_CLEAR: Vec4 = { x: 0.5, y: 1.0, z: 0.5, w: 1.0 };
const UNUSED_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

const FAR_DEPTH: float32 = 1.0;

export function setSettings(renderer: PixelArtRenderer, settings: PixelArtSettings): void {
	if (renderer.closed) { stopOnClosed("setSettings"); }
	renderer.settings = settings;
	renderer.stages = planStages(settings, renderer.toneMap !== null);
	renderer.core.changed = true;
}

export function setLook(renderer: PixelArtRenderer, look: PixelArtLook): void {
	if (renderer.closed) { stopOnClosed("setLook"); }
	look.requireFogRange("setLook");
	renderer.look = look;
	renderer.sceneColors[0] = renderer.sceneColor(LoadAction.Clear, look.background);
	renderer.core.changed = true;
}

// Rebuilds the LUT for `palette` (0xRRGGBB colors); the next frame uploads it. Turning the
// palette on or off is a setting.
export function setPalette(
	renderer: PixelArtRenderer,
	palette: Readonly<Span<uint32>>,
): Result<int32, PaletteError> {
	if (renderer.closed) { stopOnClosed("setPalette"); }
	const written: int32 = try fill(renderer.palette, palette);
	renderer.core.changed = true;
	return Result.ok(written);
}

// Whether a frame with `view` would differ from the last one drawn: the core's inputs, or a
// new view (size or sub-pixel offset). The host may skip the frame when it would not.
export function needsFrame(this renderer: PixelArtRenderer, view: LowResView): boolean {
	if (renderer.closed || renderer.core.isClosed()) { return false; }
	return renderer.core.needsFrame() || !view.sameAs(renderer.view);
}

// The low-res view for this framebuffer, with the camera's sub-pixel remainder (blit.ms).
export function viewFor(
	this renderer: PixelArtRenderer,
	framebufferWidth: int32,
	framebufferHeight: int32,
	remainderX: float32,
	remainderY: float32,
): Result<LowResView, ViewError> {
	if (renderer.closed) { stopOnClosed("viewFor"); }
	const settings: PixelArtSettings = renderer.settings;
	const view: LowResView = try lowResView(
		framebufferWidth,
		framebufferHeight,
		settings.lowResShortSide,
		settings.resolutionDivisor,
		settings.margin,
	);
	return Result.ok(view.withRemainder(remainderX, remainderY, originTopLeft()));
}

function adoptContext(renderer: PixelArtRenderer): void {
	renderer.sampler = Sampler.create(renderer.sampler.filter, renderer.sampler.wrap);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) { toneMap.bloom.adoptContext(); }
}

function resizeTargets(renderer: PixelArtRenderer, width: int32, height: int32): void {
	const color: RenderTarget = renderer.colorTarget;
	if (color.image != 0 && color.generation == contextGeneration() &&
		color.width == width && color.height == height) {
		return;
	}
	renderer.colorTarget.resize(width, height);
	renderer.normalTarget.resize(width, height);
	renderer.coverageTarget.resize(width, height);
	renderer.depthTarget.resize(width, height);
	renderer.postTarget.resize(width, height);
	renderer.overTarget.resize(width, height);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		toneMap.target.resize(width, height);
		renderer.toneMapColors[0] =
			renderer.colorTarget.asColor(LoadAction.DontCare, UNUSED_CLEAR);
	}
	renderer.targetEpoch += 1;
	const background: Vec4 = renderer.look.background;
	renderer.sceneColors[0] = renderer.sceneColor(LoadAction.Clear, background);
	renderer.sceneColors[1] = renderer.normalTarget.asColor(LoadAction.Clear, NORMAL_CLEAR);
	renderer.sceneColors[2] = renderer.coverageTarget.asColor(LoadAction.Clear, UNUSED_CLEAR);
	renderer.sceneDepth =
		renderer.depthTarget.asDepth(
			LoadAction.Clear, FAR_DEPTH, StoreAction.DontCare, renderer.core.depthStencil ? 0 : null,
		);
	renderer.translucentColors[0] = renderer.sceneColor(LoadAction.Load, UNUSED_CLEAR);
	renderer.translucentDepth =
		renderer.depthTarget.asDepth(LoadAction.Load, FAR_DEPTH, StoreAction.DontCare);
	renderer.postColors[0] = renderer.postTarget.asColor(LoadAction.DontCare, UNUSED_CLEAR);
	renderer.postColors[1] = renderer.overTarget.asColor(LoadAction.DontCare, UNUSED_CLEAR);
}

// The screen materials sample the targets and the LUT, whose views change with a resize, a
// palette upload or a new context; rewriting them each frame costs a few stores.
function bindScreenTextures(renderer: PixelArtRenderer): void {
	const context: DrawContext = renderer.core.context;
	const sampler: uint32 = renderer.sampler.asHandle();
	const packedDepth: boolean = renderer.settings.depthSource == DepthSource.NormalAlpha;
	const post: int32 = renderer.postMaterial.index;
	context.materials[post].texture0 = renderer.colorTarget.asTexture();
	context.materials[post].texture1 = renderer.normalTarget.asTexture();
	context.materials[post].texture2 = packedDepth ?
		renderer.normalTarget.asTexture() :
		renderer.depthTarget.asTexture();
	context.materials[post].texture3 = renderer.palette.texture;
	context.materials[post].texture5 = renderer.coverageTarget.asTexture();
	context.materials[post].sampler0 = sampler;
	context.materials[post].sampler1 = sampler;
	const blit: int32 = renderer.blitMaterial.index;
	context.materials[blit].texture0 = renderer.settings.postPass ?
		renderer.postTarget.asTexture() :
		renderer.colorTarget.asTexture();
	context.materials[blit].texture1 = renderer.coverageTarget.asTexture();
	context.materials[blit].sampler0 = sampler;
	const over: int32 = renderer.overMaterial.index;
	context.materials[over].texture0 = renderer.settings.postPass ?
		renderer.overTarget.asTexture() : renderer.colorTarget.asTexture();
	context.materials[over].texture1 = context.materials[blit].texture1;
	context.materials[over].sampler0 = sampler;
}

// One frame: `items` index the meshes and materials of the context the preset was made on;
// `camera` and `lights` are the scene programs' uniform blocks (shader3d.ms
// vertexParams, lightParams); `view` comes from viewFor. Answers how many items it was given.
export function prepareFrame(
	renderer: PixelArtRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	view: LowResView,
): Result<int32, PixelArtError> {
	if (renderer.closed) { stopOnClosed("prepareFrame"); }
	renderer.core.openPrepare();
	if (!renderer.look.fog.hasValidRange()) { return Result.err(PixelArtError.FogRange); }
	const context: DrawContext = renderer.core.context;
	const screens: boolean =
		context.hasMaterial(renderer.postMaterial) && context.hasMaterial(renderer.blitMaterial) &&
		context.hasMaterial(renderer.overMaterial);
	if (!screens) {
		const issued: boolean = context.issuedMaterial(renderer.postMaterial) &&
			context.issuedMaterial(renderer.blitMaterial) &&
			context.issuedMaterial(renderer.overMaterial);
		return Result.err(issued ? PixelArtError.StaleMaterial : PixelArtError.ForeignMaterial);
	}
	const kept: boolean = context.keepsItsTexture(renderer.postMaterial) &&
		context.keepsItsTexture(renderer.blitMaterial) &&
		context.keepsItsTexture(renderer.overMaterial);
	if (!kept) { return Result.err(PixelArtError.TextureReplaced); }
	const blocksKept: boolean = context.keepsItsUniforms(renderer.postMaterial) &&
		context.keepsItsUniforms(renderer.blitMaterial) &&
		context.keepsItsUniforms(renderer.overMaterial);
	if (!blocksKept) { return Result.err(PixelArtError.UniformsReplaced); }
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		const toneMapError: PixelArtError | null = screenMaterialError(context, toneMap.material);
		if (toneMapError !== null) { return Result.err(toneMapError); }
		const first: PixelArtError | null = screenMaterialError(context, toneMap.bloom.first);
		if (first !== null) { return Result.err(first); }
		const down: PixelArtError | null = screenMaterialError(context, toneMap.bloom.down);
		if (down !== null) { return Result.err(down); }
		const up: PixelArtError | null = screenMaterialError(context, toneMap.bloom.up);
		if (up !== null) { return Result.err(up); }
	}
	const shadowed: boolean = renderer.core.shadow !== null;
	if (!rampsHaveLevels(renderer.core.preset, shadowed, context, items)) {
		return Result.err(PixelArtError.RampLevels);
	}
	const _phases = try phasesFitTargets(context, items, renderer.settings.postReadsDepth());
	const clusterView: CameraView | null = renderer.core.cameraView;
	if (clusterView !== null &&
		(clusterView.texelWidth != view.width || clusterView.texelHeight != view.height)) {
		return Result.err(PixelArtError.ClusterViewSize);
	}
	const picked: Result<void, RendererError> = pickMeshLods(renderer.core, items, camera);
	if (!picked.ok) { return Result.err(fromCore(picked.error)); }
	const began: Result<boolean, RendererError> =
		beginFrame(renderer.core, items, camera, lights);
	if (!began.ok) { return Result.err(fromCore(began.error)); }
	if (began.value) {
		adoptContext(renderer);
	}
	resizeTargets(renderer, view.width, view.height);
	if (renderer.toneMap === null) {
		const core: Renderer = renderer.core;
		renderer.sceneColors[0].clear = toneMappedBackground(
			renderer.look.background, exposureMultiplier(core.exposure), core.toneMode,
		);
	}
	upload(renderer.palette);
	bindScreenTextures(renderer);
	renderer.look.writePostParams(
		renderer.settings,
		renderer.palette.levels,
		depthZeroToOne(),
		renderer.postValues,
	);
	view.writeBlitParams(renderer.blitValues);
	renderer.blitValues[4] = OFF;
	renderer.blitValues[5] = flag(renderer.settings.postPass);
	renderer.blitValues[6] = OFF;
	renderer.blitValues[7] = OFF;
	const post: Result<int32, UniformError> =
		writeUniforms(context, renderer.postBlock, renderer.postValues);
	const blit: Result<int32, UniformError> =
		writeUniforms(context, renderer.blitBlock, renderer.blitValues);
	renderer.blitValues[4] = flag(renderer.look.background.w < 1.0);
	const over: Result<int32, UniformError> =
		writeUniforms(context, renderer.overBlock, renderer.blitValues);
	if (!post.ok || !blit.ok || !over.ok) {
		return Result.err(PixelArtError.ScreenBlockLength);
	}

	if (toneMap !== null) {
		toneMap.prepare(renderer.core, renderer.sampler.asHandle());
	}

	const _casters: int32 = drawShadowPass(renderer.core, items, camera, lights);
	for (const stage of renderer.stages) {
		match (stage) {
			Stage.Scene => { drawScene(renderer, items); },
			Stage.ToneMap => { drawToneMap(renderer); },
			Stage.Post => { drawPost(renderer); },
			Stage.Blit => {},
		};
	}
	renderer.view = view;
	closePrepare(renderer.core);
	return Result.ok((items.length as int32) - renderer.core.culledCount);
}

// Ends a prepared frame whose output target the caller composites itself, in place of
// drawToScreen; the next prepareFrame is then allowed.
export function endPrepared(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("endPrepared"); }
	releasePrepared(renderer.core);
}

export function renderFrame(
	renderer: PixelArtRenderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
	view: LowResView,
): Result<int32, PixelArtError> {
	const drawn: int32 = try prepareFrame(renderer, items, camera, lights, view);
	beginScreenPass(SCREEN_CLEAR);
	drawToScreen(renderer);
	endPass();
	commit();
	return Result.ok(drawn);
}

// As ForwardRenderer's setBloom.
export function setBloom(renderer: PixelArtRenderer, settings: BloomSettings | null): void {
	if (renderer.closed) { stopOnClosed("setBloom"); }
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		toneMap.bloom.setSettings(renderer.core.context, settings);
		renderer.core.changed = true;
		return;
	}
	console.log("void3d: setBloom on a pixel-art preset made by create; bloom needs createHdr");
	unreachable;
}
