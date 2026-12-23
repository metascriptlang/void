import {
	DOOR_BUFFER_TRANSIENT, DOOR_BUFFER_VERTEX, DOOR_BUFFER_INDEX, PixelFormat, PassState, doorValid, doorOriginTopLeft,
	doorContextGeneration, doorMakeBuffer, doorMakeBufferOf, doorDestroyBuffer, doorAppendBufferOf,
	doorUpdateBufferOf, doorUpdateBufferRangeOf, doorMakeTexture, doorMakeTextureView, doorDestroyView, doorDestroyImage,
	doorUpdateTexture, doorUpdateTextureRect, doorMakeSampler, doorViewIsColorAttachment,
	doorApplyPipeline, doorApplyBindings, doorApplyUniformsOf, doorApplyScissor, doorDraw,
	doorBeginColorPass, doorEndPass, doorPassState, doorFrameIndex, DOOR_SAMPLER_BINDING_BASE,
} from "../gpu/doorGpu.ms";
import {
	DOOR_BINDING_LENGTH, DOOR_BINDING_SAMPLER, DOOR_BINDING_VIEW, DOOR_BINDING_INDEX_BUFFER,
} from "../gpu/doorWords.ms";
import {
	CMD_KIND, CMD_VERTEX_OFFSET, CMD_VERTEX_COUNT, CMD_BLEND, CMD_SAMPLER, commandViewOf,
	CMD_EFFECT, CMD_ARG0, CMD_ARG1, CMD_RT_MODE, CMD_CLEAR_R, CMD_PIPELINE, CMD_INSTANCE_OFFSET,
	CMD_INSTANCE_COUNT, CMD_CLIP_U_X, CMD_SCOPE, CMD_CLIP_ROUND_U, COMMAND_FLOATS, SAMPLER_COUNT,
	NO_SCOPE, CMD_SHADER, CMD_SHADER_BLOCK, NO_SHADER,
} from "./commandFields";
import {
	CommandKind, Pipeline, Program2D, PROGRAMS_2D, BLEND_MODES, EFFECT_FLOATS, VERTEX_FLOATS,
	EFFECT_GRADIENT_STOPS, EFFECT_GRADIENT_RAMP,
	contextCount, setContextIssuedHook, spriteRunsJoin, commandProgram, shaderPipelineSlot,
	SHADER_BLOCK_FLOATS, commandHomography, readAppTexture, AppTexture,
} from "./displayList";
import { Homography2D } from "./homography";
import {
	NO_BLOCK_SLOT, shaderBlockFloats, shaderBlockSlot, shaderTextureCount, shaderViewSlot,
	shaderSamplerSlot,
} from "./programs.ms";
import {
	INITIAL_BUFFER_BYTES, MAX_BUFFER_BYTES, ScissorRect, truncated, deviceScaleOf,
	scopeAt, scissorRectOf, growthTarget,
} from "./coverage";
import {
	UI_STRIDE, SPRITE_STRIDE, REC_SPRITE_FLOATS, UI_WORDS,
} from "./instanceLayout";
import { floatBits } from "./floatBits";
import { copyFloats, floatsMatch } from "./wordCopy";
import { zeroFloats, zeroWords } from "./zeros";
import { runningVulkan } from "../webgpu/running.ms";
import { Mat4x4f, Vec2f, Vec4f, mat4x4f, vec4f } from "../shader/std";
import { uniformSize, writeUniform } from "../shader/uniform";
import {
	BatchEffect, BatchParams, BlurParams, SPRITE_CORNERS, SPRITE_MULTI_SLOTS, SpriteParams, UiEffect,
	UiParams,
} from "./shader2d";
import {
	MAX_GLYPH_PAGES, PAGE_COVERAGE, PAGE_SDF, PAGE_RGBA, PAGE_MASK, state,
} from "./glyph/state";
import {
	void2dGlyphPageCount, void2dGlyphPageGeneration, void2dGlyphPageKind, void2dGlyphPageSize,
	void2dGlyphPageBytes, void2dGlyphPageTakeUpload, void2dGlyphPageUploadBox,
	void2dGlyphPagesMarkDirty,
} from "./glyph";
when (voidProfiler) {
	import { scissorMax, clippedArea, quadClippedArea } from "./coverage";
	import { floatOfBits } from "./floatBits";
	import {
		WORD_UI_AFFINE, WORD_UI_ORIGIN_SIZE, WORD_UI_PARAMS0, WORD_UI_COLOR_FILL, WORD_UI_CLIP_RECT,
	} from "./instanceLayout";
	import { NO_INSTANCE_CLIP } from "./displayList";
	import { clockNow } from "../platform/clockNow";
	import {
		DOOR_STAT_DRAWS, DOOR_STAT_PIPELINES, DOOR_STAT_PASSES, DOOR_STAT_BUFFER_BYTES,
		DOOR_STAT_IMAGE_BYTES, doorFrameStat,
	} from "../gpu/doorGpu.ms";
	import {
		frameClock, profileBegin, VOID2D_COUNTER_SLOTS, COUNTER_DRAWS, COUNTER_UI_INSTANCES,
		COUNTER_SPRITE_INSTANCES, COUNTER_UPLOAD_BYTES, COUNTER_UPLOADS, COUNTER_COVERED_PIXELS,
		COUNTER_TARGET_PIXELS, COUNTER_OPAQUE_PIXELS, COUNTER_FRAME_PIXELS,
	} from "./frameClock";
}

const TARGET_PASS: int32 = PassState.Target as int32;
const RGBA8: int32 = PixelFormat.Rgba8 as int32;
const R8: int32 = PixelFormat.R8 as int32;
const KIND_DRAW: int32 = CommandKind.Draw as int32;
const KIND_SCISSOR: int32 = CommandKind.Scissor as int32;
const KIND_BLUR: int32 = CommandKind.Blur as int32;
const KIND_TARGET_BEGIN: int32 = CommandKind.TargetBegin as int32;
const KIND_TARGET_END: int32 = CommandKind.TargetEnd as int32;
const PIPELINE_SPRITE: int32 = Pipeline.Sprite as int32;
const PIPELINE_UI: int32 = Pipeline.Ui as int32;
const PROGRAM_VERTEX: int32 = Program2D.Vertex as int32;
const PROGRAM_SPRITE: int32 = Program2D.Sprite as int32;
const PROGRAM_UI: int32 = Program2D.Ui as int32;
const PROGRAM_BLUR: int32 = Program2D.Blur as int32;
const PROGRAM_SPRITE_MULTI: int32 = Program2D.SpriteMulti as int32;

const SAMPLER_NEAREST: int32 = 0;
const SAMPLER_LINEAR: int32 = 1;
const SAMPLER_CLAMP: int32 = 0;
const SAMPLER_REPEAT: int32 = 1;
const MAX_RETIRED_BUFFERS: int32 = 8;
const MAX_TARGET_DEPTH: int32 = 8;
const ONE_BITS: uint32 = 0x3F800000;
const BLEND_NONE: int32 = 0;
const BLEND_ALPHA: int32 = 1;
const LIST_VERTEX: int32 = 0;
const LIST_SPRITE: int32 = 1;
const LIST_UI: int32 = 2;
const LIST_SLOT: int32 = 3;
const LIST_BUFFERS: int32 = 4;

function cornerFloats(corners: Readonly<Span<Vec2f>>): float32[] {
	const out: float32[] = [];
	for (const c of corners) {
		out.push(c.x);
		out.push(c.y);
	}
	return out;
}

// TL TR BR BL, drawn as two triangles by index, as Bevy draws a sprite (bevy_sprite
// render/mod.rs `draw_indexed(0..6, 0, range)`): four vertex invocations per instance, not six.
const UNIT_QUAD: float32[] = cornerFloats([
	SPRITE_CORNERS[0], SPRITE_CORNERS[1], SPRITE_CORNERS[2], SPRITE_CORNERS[5],
]);
const UNIT_QUAD_INDICES: uint16[] = [0, 1, 2, 0, 2, 3];
const FULLSCREEN_QUAD: float32[] = [
	-1.0, -1.0, 0.0, 0.0, 1.0, -1.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0,
	-1.0, -1.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, -1.0, 1.0, 0.0, 1.0,
];
const WHITE_TEXEL: uint8[] = [255, 255, 255, 255];

// spriteMulti joins of one command list (spriteRunsJoin): end[c] is the last command drawn with c,
// and every command of a joined group holds the group's views at tableAt, tableCount; tableCount
// is zero for a command drawn alone. A group cuts where a render target's flip changes or a
// sixteenth view would enter.
class JoinPlan {
	end: Vec<int32> = [];
	tableAt: Vec<int32> = [];
	tableCount: Vec<int32> = [];
	views: Vec<uint32> = [];
	joined: int32 = 0;
}

class PreparedContext {
	plan: JoinPlan = new JoinPlan();
	srcSlot: uint32 = 0;
	srcSlotBase: int32 = 0;
	srcVertex: uint32 = 0;
	srcSprite: uint32 = 0;
	srcUi: uint32 = 0;
	srcVertexBase: int32 = 0;
	srcSpriteBase: int32 = 0;
	srcUiBase: int32 = 0;
	spriteInstanceCount: int32 = 0;
	uiInstanceCount: int32 = 0;
	frameUploaded: boolean = false;
	frameSerial: int32 = 0;
	prepared: boolean = false;
	live: boolean = false;
}

class DisplayList {
	buf: uint32[] = [0, 0, 0, 0];
	cap: int32[] = [0, 0, 0, 0];
	slots: Vec<float32> = [];
	updatedFrame: int32 = -1;
	stale: boolean = false;
}

function fail(message: string): never {
	console.error(message);
	unreachable;
}

function clearWords(values: uint32[]): void {
	while ((values.length as int32) > 0) { values.pop(); }
}

let vbuf: uint32 = 0;
let vbufBytes: int32 = 0;
let frameBaseOffset: int32 = 0;
let frameUploaded: boolean = false;
let uiInstanceBase: int32 = 0;
let uiInstanceCount: int32 = 0;
let unitQuad: uint32 = 0;
let unitQuadIndices: uint32 = 0;
let spriteInstanceBase: int32 = 0;
let spriteInstanceCount: int32 = 0;
let srcVertex: uint32 = 0;
let srcSlot: uint32 = 0;
let srcSlotBase: int32 = 0;
let screenPlan: JoinPlan = new JoinPlan();
let pendingPlan: JoinPlan = new JoinPlan();
const targetPlan: JoinPlan = new JoinPlan();
let slotScratch: Vec<float32> = [];
let srcSprite: uint32 = 0;
let srcUi: uint32 = 0;
let srcVertexBase: int32 = 0;
let srcSpriteBase: int32 = 0;
let srcUiBase: int32 = 0;
let originTopLeft: boolean = false;
let dpiScale: float32 = 1.0;
let fsQuad: uint32 = 0;
let whiteView: uint32 = 0;
const samplers: uint32[] = zeroWords(SAMPLER_COUNT);
let pipelines: uint32[] = zeroWords(PROGRAMS_2D * 2 * BLEND_MODES);
const pageImg: uint32[] = zeroWords(MAX_GLYPH_PAGES);
const pageView: uint32[] = zeroWords(MAX_GLYPH_PAGES);
const pageGen: uint32[] = zeroWords(MAX_GLYPH_PAGES);
let atlasMade: int32 = 0;
let glyphUploads: int32 = 0;
const textGamma: float32[] = zeroFloats(4);
let textContrast: float32 = 1.0;
let glyphUploadBytes: int32 = 0;
let buffersMade: int32 = 0;
let buffersFreed: int32 = 0;
let frameOpen: boolean = false;
// The device frame a void2d frame opened in: a bracket that finds the device past it means a
// frame was submitted without void2dFrameEnd.
let frameOpenedAt: uint32 = 0;
let frameEndMissingReported: boolean = false;
let frameSerial: int32 = 0;
let frameVertexBytes: int32 = 0;
const retiredBuf: uint32[] = [];
const closedBuf: uint32[] = [];
let drawCallCount: int32 = 0;
let uploadCount: int32 = 0;
let uploadBytes: int32 = 0;
let droppedFrames: int32 = 0;
let generation: int32 = 0;
const contexts: PreparedContext[] = [];
const lists: DisplayList[] = [];

let frameUiInstances: int32 = 0;
let frameSpriteInstances: int32 = 0;
let coveredSwapchain: float64 = 0.0;
let coveredTargets: float64 = 0.0;
let coveredOpaque: float64 = 0.0;
let swapchainPixels: int32 = 0;
let swapchainPass: boolean = false;

let lastPipeline: uint32 = 0;
let paramsValid: boolean = false;
let fxValid: boolean = false;
let drawnView: uint32 = 0;
let shaderBlockValid: boolean = false;
let lastShaderBlock: int32 = 0;
let scissorApplied: boolean = false;
// The @binding slots shader2d.ms gives each program's blocks, views and samplers.
const PARAMS_SLOT: int32 = 0;
const EFFECT_SLOT: int32 = 1;
const VIEW_SLOT: int32 = 0;
const SAMPLER_SLOT: int32 = 0;

const BATCH_PARAMS_FLOATS: int32 = uniformSize<BatchParams>() / 4;
const BATCH_EFFECT_FLOATS: int32 = uniformSize<BatchEffect>() / 4;
const SPRITE_PARAMS_FLOATS: int32 = uniformSize<SpriteParams>() / 4;
const UI_PARAMS_FLOATS: int32 = uniformSize<UiParams>() / 4;
const UI_EFFECT_FLOATS: int32 = uniformSize<UiEffect>() / 4;
const BLUR_PARAMS_FLOATS: int32 = uniformSize<BlurParams>() / 4;

const drawnState: float32[] = zeroFloats(COMMAND_FLOATS);
const vertexParams: float32[] = zeroFloats(BATCH_PARAMS_FLOATS);
const lastVertexParams: float32[] = zeroFloats(BATCH_PARAMS_FLOATS);
const vertexFx: float32[] = zeroFloats(BATCH_EFFECT_FLOATS);
const lastVertexFx: float32[] = zeroFloats(BATCH_EFFECT_FLOATS);
const spriteParams: float32[] = zeroFloats(SPRITE_PARAMS_FLOATS);
const uiParams: float32[] = zeroFloats(UI_PARAMS_FLOATS);
const uiFx: float32[] = zeroFloats(UI_EFFECT_FLOATS);
const lastSpriteParams: float32[] = zeroFloats(SPRITE_PARAMS_FLOATS);
const lastUiParams: float32[] = zeroFloats(UI_PARAMS_FLOATS);
const lastUiFx: float32[] = zeroFloats(UI_EFFECT_FLOATS);
const blurParams: float32[] = zeroFloats(BLUR_PARAMS_FLOATS);
const bindWords: uint32[] = [];
const bindOffsets: int32[] = [0, 0];

export function void2dDrawCallCount(): int32 { return drawCallCount; }
export function void2dUploadCount(): int32 { return uploadCount; }
export function void2dUploadBytes(): int32 { return uploadBytes; }
export function void2dVertexBufferBytes(): int32 { return vbufBytes; }
export function void2dDroppedFrames(): int32 { return droppedFrames; }
export function void2dBuffersAlive(): int32 { return buffersMade - buffersFreed; }
export function void2dAtlasImagesAlive(): int32 { return atlasMade; }
export function void2dGlyphUploadCount(): int32 { return glyphUploads; }
export function void2dGlyphUploadBytes(): int32 { return glyphUploadBytes; }
export function void2dFrameSerial(): int32 { return frameSerial; }
export function void2dWhiteView(): uint32 { return whiteView; }

export function void2dFailPendingTargets(): never {
	fail("void2d: end2d with render-target commands pending; call flushTargets first");
}

export function void2dSetTextGamma(
	r0: float32, r1: float32, r2: float32, r3: float32, contrast: float32,
): void {
	textGamma[0] = r0;
	textGamma[1] = r1;
	textGamma[2] = r2;
	textGamma[3] = r3;
	textContrast = contrast;
}

export function void2dSetDpiScale(scale: float32): void {
	if (scale > 0.0) { dpiScale = scale; }
}

function field(cmd: Readonly<Span<float32>>, index: int32): int32 {
	return truncated(cmd[index] as float64);
}

function releaseRetiredBuffers(): void {
	for (let i: int32 = 0; i < (retiredBuf.length as int32); i++) {
		doorDestroyBuffer(retiredBuf[i]);
		buffersFreed++;
	}
	clearWords(retiredBuf);
	for (let i: int32 = 0; i < (closedBuf.length as int32); i++) {
		doorDestroyBuffer(closedBuf[i]);
		buffersFreed++;
	}
	clearWords(closedBuf);
}

function makeBuffer(usage: int32, bytes: int32, what: string): uint32 {
	const id: uint32 = doorMakeBuffer(usage, [], bytes as int64);
	if (id == 0) { fail(`void2d: the door made no ${bytes}-byte ${what} buffer`); }
	return id;
}

function makeStaticBuffer(data: Readonly<Span<float32>>, what: string): uint32 {
	const id: uint32 = doorMakeBufferOf(DOOR_BUFFER_VERTEX, data);
	if (id == 0) { fail(`void2d: the door made no ${data.length * 4}-byte ${what} buffer`); }
	return id;
}

function ensureVertexBuffer(bytes: int32): boolean {
	const want: int32 = growthTarget(vbufBytes, bytes);
	if (want <= vbufBytes) { return true; }
	if (vbuf != 0) {
		if ((retiredBuf.length as int32) >= MAX_RETIRED_BUFFERS) {
			console.error(
				`void2d: more than ${MAX_RETIRED_BUFFERS} vertex-buffer growths in one frame — frame dropped`,
			);
			return false;
		}
		retiredBuf.push(vbuf);
	}
	vbuf = makeBuffer(DOOR_BUFFER_VERTEX | DOOR_BUFFER_TRANSIENT, want, "frame vertex");
	buffersMade++;
	vbufBytes = want;
	return true;
}

export function void2dSetPipeline(slot: int32, pipeline: uint32): void {
	if (slot < 0) { fail(`void2d: no pipeline slot ${slot}`); }
	while ((pipelines.length as int32) <= slot) { pipelines.push(0); }
	pipelines[slot] = pipeline;
}

function pipelineAt(shader: int32, program: int32, target: int32, blend: int32): uint32 {
	const inRange: boolean = shader >= 0 && program >= 0 && program < PROGRAMS_2D &&
		target >= 0 && target <= 1 && blend >= 0 && blend < BLEND_MODES;
	const slot: int32 = inRange ? shaderPipelineSlot(shader, program, target, blend) : -1;
	const id: uint32 = inRange && slot < (pipelines.length as int32) ? pipelines[slot] : 0;
	if (id == 0) {
		fail(
			`void2d: replay reached shader ${shader} program ${program}, ` +
			`${target != 0 ? "offscreen" : "screen"} target, blend ${blend}, which flushTargets ` +
			"did not prepare",
		);
	}
	return id;
}

function commandPipeline(
	cmd: Readonly<Span<float32>>, program: int32, rt: boolean, blend: int32,
): uint32 {
	return pipelineAt(field(cmd, CMD_SHADER), program, rt ? 1 : 0, blend);
}

export function writeAppTextures(
	words: uint32[], cmd: Readonly<Span<float32>>, program: int32, blocks: Readonly<Span<float32>>,
): void {
	const shader: int32 = field(cmd, CMD_SHADER);
	if (shader == NO_SHADER) { return; }
	const count: int32 = shaderTextureCount(shader);
	const row: int32 = field(cmd, CMD_SHADER_BLOCK);
	for (let t: int32 = 0; t < count; t++) {
		const viewSlot: int32 = shaderViewSlot(shader, program, t);
		if (viewSlot == NO_BLOCK_SLOT) { continue; }
		if (row < 0 || (row + 1) * SHADER_BLOCK_FLOATS > (blocks.length as int32)) {
			fail(`void2d: a draw names shader block ${row}, past the ${blocks.length} floats recorded`);
		}
		const bound: AppTexture = readAppTexture(blocks, row, count, t);
		words[DOOR_BINDING_VIEW + viewSlot] = bound.view == 0 ? whiteView : bound.view;
		words[DOOR_BINDING_SAMPLER + shaderSamplerSlot(shader, program, t) - DOOR_SAMPLER_BINDING_BASE] =
			samplers[bound.sampler];
	}
}

function applyShaderBlock(
	cmd: Readonly<Span<float32>>, program: int32, blocks: Readonly<Span<float32>>,
): void {
	const shader: int32 = field(cmd, CMD_SHADER);
	if (shader == NO_SHADER) { return; }
	const slot: int32 = shaderBlockSlot(shader, program);
	if (slot == NO_BLOCK_SLOT) { return; }
	const row: int32 = field(cmd, CMD_SHADER_BLOCK);
	if (shaderBlockValid && row == lastShaderBlock) { return; }
	const from: int32 = row * SHADER_BLOCK_FLOATS;
	const to: int32 = from + shaderBlockFloats(shader);
	if (row < 0 || to > (blocks.length as int32)) {
		fail(`void2d: a draw names shader block ${row}, past the ${blocks.length} floats recorded`);
	}
	doorApplyUniformsOf(slot, blocks[from..to]);
	lastShaderBlock = row;
	shaderBlockValid = true;
}

function sourceOf(cmd: Readonly<Span<float32>>): int32 {
	const source: int32 = field(cmd, CMD_SAMPLER);
	if (source < 0 || source >= 2 * SAMPLER_COUNT) {
		fail(`void2d: a command's sampler field is ${source}, outside 0..${2 * SAMPLER_COUNT - 1}`);
	}
	return source;
}

function samplerOf(cmd: Readonly<Span<float32>>): int32 { return sourceOf(cmd) % SAMPLER_COUNT; }

function premultipliedSource(cmd: Readonly<Span<float32>>): boolean {
	return sourceOf(cmd) >= SAMPLER_COUNT;
}

function sampledTarget(view: uint32): boolean { return doorViewIsColorAttachment(view) != 0; }

function makeContextResources(): void {
	ensureVertexBuffer(INITIAL_BUFFER_BYTES);
	originTopLeft = doorOriginTopLeft() != 0;
	unitQuad = makeStaticBuffer(UNIT_QUAD, "unit quad");
	buffersMade++;
	unitQuadIndices = doorMakeBufferOf(DOOR_BUFFER_INDEX, UNIT_QUAD_INDICES);
	if (unitQuadIndices == 0) { fail("void2d: the door made no unit quad index buffer"); }
	buffersMade++;
	fsQuad = makeStaticBuffer(FULLSCREEN_QUAD, "fullscreen quad");
	buffersMade++;
	whiteView = doorMakeTextureView(doorMakeTexture(1, 1, RGBA8, WHITE_TEXEL));
	for (let i: int32 = 0; i < SAMPLER_COUNT; i++) {
		const smooth: boolean = (i & 2) != 0;
		const wrap: boolean = (i & 1) != 0;
		samplers[i] = doorMakeSampler(
			smooth ? SAMPLER_LINEAR : SAMPLER_NEAREST, wrap ? SAMPLER_REPEAT : SAMPLER_CLAMP,
		);
	}
	generation = doorContextGeneration();
}

export function void2dSetup(): void {
	setContextIssuedHook(reserveContext);
	reserveContext(contextCount() - 1);
	if (generation != 0) { forgetContextResources(); }
	makeContextResources();
}

function dropReleasedPageImage(page: int32): void {
	if (pageImg[page] == 0 || pageGen[page] == void2dGlyphPageGeneration(page)) { return; }
	if (state.pages[page].image == pageImg[page]) { state.pages[page].image = 0; }
	doorDestroyView(pageView[page]);
	doorDestroyImage(pageImg[page]);
	pageImg[page] = 0;
	pageView[page] = 0;
}

export function void2dGlyphPageView(page: int32): uint32 {
	if (page < 0 || page >= MAX_GLYPH_PAGES || doorValid() == 0) { return 0; }
	dropReleasedPageImage(page);
	if (pageImg[page] == 0) {
		const pageGeneration: uint32 = void2dGlyphPageGeneration(page);
		if (pageGeneration == 0) { return 0; }
		const size: int32 = void2dGlyphPageSize(page);
		if (size <= 0) { return 0; }
		const kind: int32 = void2dGlyphPageKind(page);
		if (kind != PAGE_COVERAGE && kind != PAGE_SDF && kind != PAGE_RGBA && kind != PAGE_MASK) {
			console.error(`void2d: no image format for glyph page ${page} of kind ${kind}`);
			return 0;
		}
		pageImg[page] = doorMakeTexture(size, size, kind == PAGE_RGBA ? RGBA8 : R8, []);
		pageView[page] = doorMakeTextureView(pageImg[page]);
		pageGen[page] = pageGeneration;
		state.pages[page].image = pageImg[page];
		atlasMade++;
	}
	return pageView[page];
}

function glyphPageViewKind(view: uint32): int32 {
	if (view == 0) { return -1; }
	for (let i: int32 = 0; i < MAX_GLYPH_PAGES; i++) {
		if (pageView[i] == view) {
			const kind: int32 = void2dGlyphPageKind(i);
			return kind < 0 ? -2 : kind;
		}
	}
	return -1;
}

function glyphPageViewMode(view: uint32): float32 {
	const kind: int32 = glyphPageViewKind(view);
	if (kind == -1) { return 0.0; }
	if (kind == PAGE_COVERAGE) { return 1.0; }
	if (kind == PAGE_SDF) { return 2.0; }
	if (kind == PAGE_MASK) { return 1.0; }
	if (kind == PAGE_RGBA) { return 0.0; }
	fail(`void2d: glyph page view ${view} of kind ${kind} has no shader mode`);
}

function applyScissor(
	cmd: Readonly<Span<float32>>, scopes: Readonly<Span<float32>>, scopeCount: int32,
	fbW: float32, fbH: float32,
): void {
	const rect: ScissorRect = scissorRectOf(
		cmd, scopes, scopeAt(cmd, scopeCount, scopes.length > 0), dpiScale, fbW, fbH,
	);
	doorApplyScissor(rect.x0, rect.y0, rect.x1 - rect.x0, rect.y1 - rect.y0);
}

when (voidProfiler) {
	function addCoverage(area: float64, opaque: boolean): void {
		if (swapchainPass) {
			coveredSwapchain += area;
			if (opaque) { coveredOpaque += area; }
		} else {
			coveredTargets += area;
		}
	}

	function opaqueBlend(blend: int32): boolean { return blend == BLEND_NONE || blend == BLEND_ALPHA; }

	function coverAffineQuad(
		affine: Readonly<Span<float32>>, at: int32, ox: float64, oy: float64, lx0: float64,
		ly0: float64, lx1: float64, ly1: float64, cmd: Readonly<Span<float32>>,
		scopes: Readonly<Span<float32>>, scope: int32, rect: ScissorRect, opaque: boolean,
		blend: int32,
	): void {
		const shiftX: float64 = scope >= 0 ? scopes[scope] as float64 : 0.0;
		const shiftY: float64 = scope >= 0 ? scopes[scope + 1] as float64 : 0.0;
		const area: float64 = quadClippedArea(
			affine, at, ox + shiftX, oy + shiftY, lx0, ly0, lx1, ly1,
			deviceScaleOf(cmd, dpiScale) as float64, rect,
		);
		addCoverage(area, opaque && opaqueBlend(blend));
	}

	function uiLane(words: Readonly<Span<uint32>>, at: int32): float64 {
		return floatOfBits(words[at]) as float64;
	}

	function deviceEdge(edge: float64, shift: float64, scale: float64): int32 {
		return Math.round((edge + shift) * scale) as int32;
	}

	// The run's scissor narrowed by the instance's own clip lane, which is snapped to device
	// pixels before the scope's whole-pixel shift.
	function instanceRect(
		rect: ScissorRect, cpuUi: Readonly<Span<uint32>>, at: int32, scale: float64,
		shiftX: float64, shiftY: float64,
	): ScissorRect {
		const c: int32 = at + WORD_UI_CLIP_RECT;
		if (floatOfBits(cpuUi[c + 2]) >= NO_INSTANCE_CLIP) { return rect; }
		const x0: int32 = deviceEdge(uiLane(cpuUi, c), shiftX, scale);
		const y0: int32 = deviceEdge(uiLane(cpuUi, c + 1), shiftY, scale);
		const x1: int32 = deviceEdge(uiLane(cpuUi, c + 2), shiftX, scale);
		const y1: int32 = deviceEdge(uiLane(cpuUi, c + 3), shiftY, scale);
		return {
			x0: x0 > rect.x0 ? x0 : rect.x0, y0: y0 > rect.y0 ? y0 : rect.y0,
			x1: x1 < rect.x1 ? x1 : rect.x1, y1: y1 < rect.y1 ? y1 : rect.y1,
		};
	}

	function coverUiRun(
		cmd: Readonly<Span<float32>>, count: int32, blend: int32, fbW: float32, fbH: float32,
		scopes: Readonly<Span<float32>>, scopeCount: int32, cpuUi: Readonly<Span<uint32>>,
	): void {
		if (cpuUi.length == 0) { return; }
		const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
		const rect: ScissorRect = scissorRectOf(cmd, scopes, scope, dpiScale, fbW, fbH);
		const scale: float64 = deviceScaleOf(cmd, dpiScale) as float64;
		const shiftX: float64 = scope >= 0 ? scopes[scope] as float64 : 0.0;
		const shiftY: float64 = scope >= 0 ? scopes[scope + 1] as float64 : 0.0;
		const effected: boolean = field(cmd, CMD_EFFECT) >= 0;
		for (let i: int32 = 0; i < count; i++) {
			const at: int32 = (field(cmd, CMD_INSTANCE_OFFSET) + i) * UI_WORDS;
			const a: int32 = at + WORD_UI_AFFINE;
			const affine: float32[4] = [
				floatOfBits(cpuUi[a]), floatOfBits(cpuUi[a + 1]),
				floatOfBits(cpuUi[a + 2]), floatOfBits(cpuUi[a + 3]),
			];
			const mode: int32 = truncated(uiLane(cpuUi, at + WORD_UI_PARAMS0));
			const sx: float64 = Math.hypot(affine[0] as float64, affine[1] as float64) * scale;
			const sy: float64 = Math.hypot(affine[2] as float64, affine[3] as float64) * scale;
			const s: float64 = Math.sqrt(sx * sy);
			const aa: float64 = (mode == 2 || s <= 0.0) ? 0.0 : 1.0 / s;
			const ix: float64 = aa;
			const iy: float64 = mode == 5 ? 0.0 : aa;
			const opaqueFill: boolean = (cpuUi[at + WORD_UI_COLOR_FILL] >> 24) == 0xFF;
			const origin: int32 = at + WORD_UI_ORIGIN_SIZE;
			coverAffineQuad(
				affine, 0, uiLane(cpuUi, origin), uiLane(cpuUi, origin + 1), -ix, -iy,
				uiLane(cpuUi, origin + 2) + ix, uiLane(cpuUi, origin + 3) + iy, cmd, scopes, scope,
				instanceRect(rect, cpuUi, at, scale, shiftX, shiftY),
				mode == 0 && opaqueFill && !effected, blend,
			);
		}
	}

	function coverSpriteRun(
		cmd: Readonly<Span<float32>>, count: int32, blend: int32, fbW: float32, fbH: float32,
		scopes: Readonly<Span<float32>>, scopeCount: int32, cpuSprites: Readonly<Span<float32>>,
	): void {
		if (cpuSprites.length == 0) { return; }
		const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
		const rect: ScissorRect = scissorRectOf(cmd, scopes, scope, dpiScale, fbW, fbH);
		for (let i: int32 = 0; i < count; i++) {
			const at: int32 = (field(cmd, CMD_INSTANCE_OFFSET) + i) * REC_SPRITE_FLOATS;
			coverAffineQuad(
				cpuSprites, at, cpuSprites[at + 4] as float64, cpuSprites[at + 5] as float64, 0.0, 0.0,
				cpuSprites[at + 6] as float64, cpuSprites[at + 7] as float64, cmd, scopes, scope, rect,
				false, blend,
			);
		}
	}

	function coverVertexRun(
		cmd: Readonly<Span<float32>>, count: int32, blend: int32, view: uint32, fbW: float32,
		fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
		cpuVertices: Readonly<Span<float32>>,
	): void {
		if (cpuVertices.length == 0) { return; }
		const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
		const rect: ScissorRect = scissorRectOf(cmd, scopes, scope, dpiScale, fbW, fbH);
		const scale: float64 = deviceScaleOf(cmd, dpiScale) as float64;
		const shiftX: float64 = scope >= 0 ? scopes[scope] as float64 : 0.0;
		const shiftY: float64 = scope >= 0 ? scopes[scope + 1] as float64 : 0.0;
		const first: int32 = field(cmd, CMD_VERTEX_OFFSET) * VERTEX_FLOATS;
		const plain: boolean = view == whiteView && field(cmd, CMD_EFFECT) < 0 && opaqueBlend(blend);
		const m: Homography2D = commandHomography(cmd, 0);
		let triangle: float64[6] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
		for (let i: int32 = 0; i + 2 < count; i += 3) {
			let opaque: boolean = plain;
			let seen: boolean = true;
			for (let k: int32 = 0; k < 3; k++) {
				const p: int32 = first + (i + k) * VERTEX_FLOATS;
				const x: float32 = cpuVertices[p];
				const y: float32 = cpuVertices[p + 1];
				const w: float32 = m.g * x + m.h * y + m.i;
				if (!(w > 0.0)) { seen = false; }
				const px: float64 = ((m.a * x + m.c * y + m.tx) / w) as float64;
				const py: float64 = ((m.b * x + m.d * y + m.ty) / w) as float64;
				triangle[k * 2] = (px + shiftX) * scale;
				triangle[k * 2 + 1] = (py + shiftY) * scale;
				if (cpuVertices[p + 7] < 1.0) { opaque = false; }
			}
			if (seen) { addCoverage(clippedArea(triangle[0..6], 3, rect), opaque); }
		}
	}

	function coveredInt(pixels: float64): int32 {
		return pixels >= 2147483647.0 ? 2147483647 : truncated(pixels + 0.5);
	}
}

export function void2dFrameBegin(): void {
	if (frameOpen) {
		if (!frameEndMissingReported && doorValid() != 0 && doorFrameIndex() != frameOpenedAt) {
			frameEndMissingReported = true;
			console.error(
				"void2d: a frame was submitted without void2dFrameEnd - is it being called after the " +
				"submit? until it is, the glyph atlas will not upload and retired resources will not be freed",
			);
		}
		return;
	}
	frameOpen = true;
	frameOpenedAt = doorValid() != 0 ? doorFrameIndex() : 0;
	when (voidProfiler) {
		profileBegin();
		frameUiInstances = 0;
		frameSpriteInstances = 0;
		coveredSwapchain = 0.0;
		coveredTargets = 0.0;
		coveredOpaque = 0.0;
		swapchainPixels = 0;
	}
	adoptContext();
	releaseRetiredBuffers();
	drawCallCount = 0;
	uploadCount = 0;
	uploadBytes = 0;
	glyphUploads = 0;
	glyphUploadBytes = 0;
	frameVertexBytes = 0;
}

// Whether a frame was seen submitted without void2dFrameEnd (reported once, on the console).
export function void2dFrameEndMissed(): boolean {
	return frameEndMissingReported;
}

export function void2dFrameEnd(): void {
	frameOpen = false;
	frameSerial++;
	when (voidProfiler) {
		let counters: int32[9] = [0, 0, 0, 0, 0, 0, 0, 0, 0];
		counters[COUNTER_DRAWS] = drawCallCount;
		counters[COUNTER_UI_INSTANCES] = frameUiInstances;
		counters[COUNTER_SPRITE_INSTANCES] = frameSpriteInstances;
		counters[COUNTER_UPLOAD_BYTES] = uploadBytes;
		counters[COUNTER_UPLOADS] = uploadCount;
		counters[COUNTER_COVERED_PIXELS] = coveredInt(coveredSwapchain);
		counters[COUNTER_TARGET_PIXELS] = coveredInt(coveredTargets);
		counters[COUNTER_OPAQUE_PIXELS] = coveredInt(coveredOpaque);
		counters[COUNTER_FRAME_PIXELS] = swapchainPixels;
		const valid: boolean = doorValid() != 0;
		frameClock.commit(clockNow(), frameSerial, counters[0..VOID2D_COUNTER_SLOTS], {
			valid,
			draws: valid ? doorFrameStat(DOOR_STAT_DRAWS) : 0,
			pipelines: valid ? doorFrameStat(DOOR_STAT_PIPELINES) : 0,
			passes: valid ? doorFrameStat(DOOR_STAT_PASSES) : 0,
			bufferBytes: valid ? doorFrameStat(DOOR_STAT_BUFFER_BYTES) : 0,
			imageBytes: valid ? doorFrameStat(DOOR_STAT_IMAGE_BYTES) : 0,
		});
	}
}

function reserveContext(id: int32): void {
	while ((contexts.length as int32) <= id) { contexts.push(new PreparedContext()); }
	while ((lists.length as int32) <= id) { lists.push(new DisplayList()); }
}

function contextAt(id: int32): PreparedContext {
	if (id >= (contexts.length as int32)) { fail(`void2d: context ${id} was never issued`); }
	return contexts[id];
}

export function void2dRememberContext(id: int32, live: boolean): void {
	if (id < 0) { fail(`void2d: cannot remember context ${id} — invalid id`); }
	const c: PreparedContext = contextAt(id);
	const held: JoinPlan = c.plan;
	c.plan = pendingPlan;
	pendingPlan = held;
	c.srcSlot = srcSlot;
	c.srcSlotBase = srcSlotBase;
	c.srcVertex = srcVertex;
	c.srcSprite = srcSprite;
	c.srcUi = srcUi;
	c.srcVertexBase = srcVertexBase;
	c.srcSpriteBase = srcSpriteBase;
	c.srcUiBase = srcUiBase;
	c.spriteInstanceCount = spriteInstanceCount;
	c.uiInstanceCount = uiInstanceCount;
	c.frameUploaded = frameUploaded;
	c.frameSerial = frameSerial;
	c.prepared = true;
	c.live = live;
}

export function void2dActivateContext(id: int32): boolean {
	if (id < 0 || id >= (contexts.length as int32) || !contexts[id].prepared) {
		fail(`void2d: cannot activate context ${id} — never prepared`);
	}
	const c: PreparedContext = contexts[id];
	if (c.frameSerial != frameSerial) {
		fail(
			`void2d: cannot activate context ${id} — prepared frame ${c.frameSerial} expired ` +
			`(current ${frameSerial})`,
		);
	}
	if (c.live && !c.frameUploaded) {
		fail(`void2d: cannot activate context ${id} — prepared draw has no uploaded sources`);
	}
	screenPlan = c.plan;
	srcSlot = c.srcSlot;
	srcSlotBase = c.srcSlotBase;
	srcVertex = c.srcVertex;
	srcSprite = c.srcSprite;
	srcUi = c.srcUi;
	srcVertexBase = c.srcVertexBase;
	srcSpriteBase = c.srcSpriteBase;
	srcUiBase = c.srcUiBase;
	spriteInstanceCount = c.spriteInstanceCount;
	uiInstanceCount = c.uiInstanceCount;
	frameUploaded = c.live ? c.frameUploaded : false;
	return c.live;
}

function applyBindings(
	vertex0: uint32, vertex1: uint32, offset0: int32, offset1: int32, viewSlot: int32, view: uint32,
	samplerSlot: int32, sampler: uint32, indices: uint32 = 0, appCmd: Readonly<Span<float32>> = [],
	program: int32 = 0, blocks: Readonly<Span<float32>> = [],
): void {
	while ((bindWords.length as int32) < DOOR_BINDING_LENGTH) { bindWords.push(0); }
	for (let i: int32 = 0; i < DOOR_BINDING_LENGTH; i++) { bindWords[i] = 0; }
	bindOffsets[0] = offset0;
	bindOffsets[1] = offset1;
	bindWords[0] = vertex0;
	bindWords[1] = vertex1;
	bindWords[DOOR_BINDING_INDEX_BUFFER] = indices;
	bindWords[DOOR_BINDING_VIEW + viewSlot] = view;
	bindWords[DOOR_BINDING_SAMPLER + samplerSlot] = sampler;
	if (appCmd.length > 0) { writeAppTextures(bindWords, appCmd, program, blocks); }
	doorApplyBindings(bindWords[0..DOOR_BINDING_LENGTH], bindOffsets[0..2]);
}

function void2dBlur(srcView: uint32, dirX: float32, dirY: float32, blend: int32): void {
	doorApplyPipeline(pipelineAt(NO_SHADER, PROGRAM_BLUR, 1, blend));
	applyBindings(fsQuad, 0, 0, 0, VIEW_SLOT, srcView, SAMPLER_SLOT, samplers[2]);
	const params: BlurParams = { dir: vec4f(dirX, dirY, 0.0, 0.0) };
	writeUniform<BlurParams>(blurParams, 0, params);
	doorApplyUniformsOf(PARAMS_SLOT, blurParams[0..BLUR_PARAMS_FLOATS]);
	doorDraw(0, 6, 1);
}

function uploadGlyphPages(): void {
	const count: int32 = void2dGlyphPageCount();
	for (let page: int32 = 0; page < count && page < MAX_GLYPH_PAGES; page++) {
		dropReleasedPageImage(page);
		if (pageImg[page] == 0 || void2dGlyphPageTakeUpload(page) == 0) { continue; }
		let bytes: int32 = void2dGlyphPageBytes(page);
		const size: int32 = void2dGlyphPageSize(page);
		const box: Vec<int32> = void2dGlyphPageUploadBox(page);
		const w: int32 = box[2] - box[0];
		const h: int32 = box[3] - box[1];
		const texels: uint8[] = state.pages[page].texels;
		if (w >= size && h >= size) {
			doorUpdateTexture(pageImg[page], texels[0..bytes]);
		} else {
			const bytesPerPixel: int32 = bytes / (size * size);
			const stride: int32 = size * bytesPerPixel;
			const first: int32 = box[1] * stride + box[0] * bytesPerPixel;
			bytes = (h - 1) * stride + w * bytesPerPixel;
			doorUpdateTextureRect(pageImg[page], box[0], box[1], w, h, stride, texels[first..first + bytes]);
		}
		glyphUploads++;
		glyphUploadBytes += bytes;
	}
}

function appendFrame<T>(data: Readonly<Span<T>>): int64 {
	const at: int64 = doorAppendBufferOf(vbuf, data);
	if (at < 0) {
		droppedFrames++;
		console.error(
			`void2d: ${(data.length as int64) * (sizeof(T) as int64)} bytes did not fit the ` +
			`${vbufBytes}-byte vertex buffer after ${frameVertexBytes} this frame — frame dropped`,
		);
	}
	return at;
}

function replayView(cmds: Readonly<Span<float32>>, base: int32): uint32 {
	const view: uint32 = commandViewOf(cmds[base..base + COMMAND_FLOATS]);
	return view == 0 ? whiteView : view;
}

function slotIn(views: Readonly<Span<uint32>>, from: int32, view: uint32): int32 {
	for (let k: int32 = from; k < (views.length as int32); k++) {
		if (views[k] == view) { return k - from; }
	}
	return -1;
}

function isSpriteDraw(cmds: Readonly<Span<float32>>, base: int32): boolean {
	return field(cmds[base..base + COMMAND_FLOATS], CMD_KIND) == KIND_DRAW &&
		field(cmds[base..base + COMMAND_FLOATS], CMD_PIPELINE) == PIPELINE_SPRITE;
}

// Fills `plan` for `count` commands and writes each joined instance's slot into slotScratch,
// which holds one float per instance of the sprite stream; an instance drawn alone keeps whatever
// its float held, because only spriteMulti reads the stream.
function planJoins(cmds: Readonly<Span<float32>>, count: int32, plan: JoinPlan, sprites: int32): void {
	plan.end.length = 0;
	plan.tableAt.length = 0;
	plan.tableCount.length = 0;
	plan.views.length = 0;
	plan.joined = 0;
	let i: int32 = 0;
	while (i < count) {
		let j: int32 = i;
		const at: int32 = plan.views.length as int32;
		if (isSpriteDraw(cmds, i * COMMAND_FLOATS)) {
			const first: uint32 = replayView(cmds, i * COMMAND_FLOATS);
			const flipped: boolean = sampledTarget(first);
			plan.views.push(first);
			while (j + 1 < count && spriteRunsJoin(cmds, j * COMMAND_FLOATS, (j + 1) * COMMAND_FLOATS)) {
				const next: uint32 = replayView(cmds, (j + 1) * COMMAND_FLOATS);
				if (sampledTarget(next) != flipped) { break; }
				if (slotIn(plan.views, at, next) < 0) {
					if ((plan.views.length as int32) - at == SPRITE_MULTI_SLOTS) { break; }
					plan.views.push(next);
				}
				j++;
			}
			if (j == i) { plan.views.length = at; }
		}
		const n: int32 = (plan.views.length as int32) - at;
		for (let c: int32 = i; c <= j; c++) {
			plan.end.push(j);
			plan.tableAt.push(at);
			plan.tableCount.push(n);
			if (n == 0) { continue; }
			const base: int32 = c * COMMAND_FLOATS;
			const offset: int32 = field(cmds[base..base + COMMAND_FLOATS], CMD_INSTANCE_OFFSET);
			const instances: int32 = field(cmds[base..base + COMMAND_FLOATS], CMD_INSTANCE_COUNT);
			if (offset < 0 || offset + instances > sprites) {
				fail(`void2d: sprite run ${c} reads instances ${offset}..${offset + instances} of ${sprites}`);
			}
			while ((slotScratch.length as int32) < sprites) { slotScratch.push(0.0); }
			const slot: float32 = slotIn(plan.views, at, replayView(cmds, base)) as float32;
			for (let k: int32 = offset; k < offset + instances; k++) { slotScratch[k] = slot; }
			plan.joined += instances;
		}
		i = j + 1;
	}
}

function planFrame(
	screen: Readonly<Span<float32>>, screenCount: int32,
	targets: Readonly<Span<float32>>, targetCount: int32, sprites: int32,
): int64 {
	planJoins(screen, screenCount, pendingPlan, sprites);
	planJoins(targets, targetCount, targetPlan, sprites);
	srcSlot = 0;
	srcSlotBase = 0;
	return pendingPlan.joined + targetPlan.joined > 0 ? (sprites as int64) * 4 : 0;
}

function uploadSlots(sprites: int32): boolean {
	const at: int64 = appendFrame(slotScratch[0..sprites]);
	if (at < 0) { return false; }
	srcSlot = vbuf;
	srcSlotBase = at as int32;
	uploadCount++;
	uploadBytes += sprites * 4;
	return true;
}

export function void2dReplayTargets(
	screenCommands: Readonly<Span<float32>>, screenCommandCount: int32,
	targetCommands: Readonly<Span<float32>>, targetCommandCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	vertices: Readonly<Span<float32>>, vertexCount: int32,
	spriteInstances: Readonly<Span<float32>>, spriteCount: int32,
	uiInstances: Readonly<Span<uint32>>, uiCount: int32,
): boolean {
	frameUploaded = false;
	frameBaseOffset = 0;
	spriteInstanceBase = 0;
	spriteInstanceCount = spriteCount;
	uiInstanceBase = 0;
	uiInstanceCount = uiCount;

	const vertexBytes: int64 = (vertexCount as int64) * VERTEX_FLOATS * 4;
	const spriteBytes: int64 = (spriteCount as int64) * SPRITE_STRIDE;
	const uiBytes: int64 = (uiCount as int64) * UI_STRIDE;
	const slotBytes: int64 = planFrame(
		screenCommands, screenCommandCount, targetCommands, targetCommandCount, spriteCount,
	);
	const frameBytes: int64 = (frameVertexBytes as int64) + vertexBytes + spriteBytes + uiBytes +
		slotBytes;
	if (frameBytes > (MAX_BUFFER_BYTES as int64)) {
		droppedFrames++;
		console.error(
			`void2d: frame needs ${frameBytes} bytes of geometry, cap is ${MAX_BUFFER_BYTES} — ` +
			"frame dropped",
		);
		return false;
	}
	if (!ensureVertexBuffer(frameBytes as int32)) {
		droppedFrames++;
		return false;
	}
	uploadGlyphPages();

	if (vertexBytes > 0) {
		const at: int64 = appendFrame(vertices[0..vertexCount * VERTEX_FLOATS]);
		if (at < 0) { return false; }
		frameBaseOffset = at as int32;
		uploadCount++;
		uploadBytes += vertexBytes as int32;
	}
	if (spriteBytes > 0) {
		const at: int64 = appendFrame(spriteInstances[0..spriteCount * REC_SPRITE_FLOATS]);
		if (at < 0) { return false; }
		spriteInstanceBase = at as int32;
		uploadCount++;
		uploadBytes += spriteBytes as int32;
	}
	if (uiBytes > 0) {
		const at: int64 = appendFrame(uiInstances[0..uiCount * UI_WORDS]);
		if (at < 0) { return false; }
		uiInstanceBase = at as int32;
		uploadCount++;
		uploadBytes += uiBytes as int32;
	}
	if (slotBytes > 0 && !uploadSlots(spriteCount)) { return false; }
	if (vertexBytes > 0 || spriteBytes > 0 || uiBytes > 0 || slotBytes > 0) {
		frameVertexBytes = frameBytes as int32;
	}
	srcVertex = vbuf;
	srcSprite = vbuf;
	srcUi = vbuf;
	srcVertexBase = frameBaseOffset;
	srcSpriteBase = spriteInstanceBase;
	srcUiBase = uiInstanceBase;
	frameUploaded = true;
	if (targetCommandCount > 0) {
		runCommands(
			targetCommands, targetCommandCount, targetPlan, 0, effects, effectCount, blocks, scopes,
			scopeCount, vertices, spriteInstances, uiInstances, 0.0, 0.0,
		);
	}
	return true;
}

function listAt(id: int32): DisplayList {
	if (id >= (lists.length as int32)) { fail(`void2d: list ${id} was never issued`); }
	return lists[id];
}

export function void2dReleaseList(id: int32): void {
	if (id < 0) { fail(`void2d: cannot release list ${id} — invalid id`); }
	if (id < (contexts.length as int32)) { contexts[id] = new PreparedContext(); }
	if (id >= (lists.length as int32)) { return; }
	const l: DisplayList = lists[id];
	for (let i: int32 = 0; i < LIST_BUFFERS; i++) {
		if (l.buf[i] == 0) { continue; }
		if (frameOpen) {
			closedBuf.push(l.buf[i]);
		} else {
			doorDestroyBuffer(l.buf[i]);
			buffersFreed++;
		}
	}
	lists[id] = new DisplayList();
}

function forgetContextResources(): void {
	vbuf = 0;
	vbufBytes = 0;
	for (let i: int32 = 0; i < (pipelines.length as int32); i++) { pipelines[i] = 0; }
	for (let i: int32 = 0; i < MAX_GLYPH_PAGES; i++) {
		pageImg[i] = 0;
		pageView[i] = 0;
	}
	for (const page of state.pages) { page.image = 0; }
	clearWords(retiredBuf);
	clearWords(closedBuf);
	for (let i: int32 = 0; i < (lists.length as int32); i++) {
		for (let which: int32 = 0; which < LIST_BUFFERS; which++) {
			lists[i].buf[which] = 0;
			lists[i].cap[which] = 0;
		}
		lists[i].stale = true;
	}
	for (let i: int32 = 0; i < (contexts.length as int32); i++) {
		contexts[i].srcVertex = 0;
		contexts[i].srcSprite = 0;
		contexts[i].srcSlot = 0;
		contexts[i].srcUi = 0;
		contexts[i].prepared = false;
	}
	buffersMade = 0;
	buffersFreed = 0;
	atlasMade = 0;
	void2dGlyphPagesMarkDirty();
}

function adoptContext(): void {
	if (generation == 0) { return; }
	if (doorValid() == 0) {
		forgetContextResources();
		unitQuad = 0;
		unitQuadIndices = 0;
		fsQuad = 0;
		whiteView = 0;
		for (let i: int32 = 0; i < SAMPLER_COUNT; i++) { samplers[i] = 0; }
		generation = 0;
		return;
	}
	if (doorContextGeneration() == generation) { return; }
	forgetContextResources();
	makeContextResources();
}

function ensureListBuffer(l: DisplayList, which: int32, bytes: int32): boolean {
	if (l.buf[which] != 0 && bytes <= l.cap[which]) { return true; }
	const want: int32 = growthTarget(l.cap[which], bytes);
	if (want == 0) { return false; }
	if (l.buf[which] != 0) {
		if ((retiredBuf.length as int32) >= MAX_RETIRED_BUFFERS) { return false; }
		retiredBuf.push(l.buf[which]);
	}
	l.buf[which] = makeBuffer(DOOR_BUFFER_VERTEX, want, "display list");
	buffersMade++;
	l.cap[which] = want;
	return true;
}

function writeListBuffer<T>(l: DisplayList, which: int32, data: Readonly<Span<T>>): boolean {
	const bytes: int64 = (data.length as int64) * (sizeof(T) as int64);
	if (bytes == 0) { return true; }
	if (!ensureListBuffer(l, which, bytes as int32)) { return false; }
	if (doorUpdateBufferOf(l.buf[which], data) == 0) { return false; }
	uploadCount++;
	uploadBytes += bytes as int32;
	return true;
}

let uiRangeOrder: Vec<int32> = [];

// Two dirty ranges closer than this many instances upload as one write: a write costs a staging
// buffer and a blit on Metal (3.3 us measured), the clean instances between copy in well under one.
const UI_RANGE_MERGE_GAP: int32 = 32;

function writeUiRanges(
	l: DisplayList, uiInstances: Readonly<Span<uint32>>, ranges: Readonly<Span<int32>>, count: int32,
	uiCount: int32,
): boolean {
	uiRangeOrder.length = 0;
	for (let r: int32 = 0; r < count; r++) {
		let at: int32 = uiRangeOrder.length as int32;
		uiRangeOrder.push(r);
		while (at > 0 && ranges[uiRangeOrder[at - 1] * 2] > ranges[r * 2]) {
			uiRangeOrder[at] = uiRangeOrder[at - 1];
			at--;
		}
		uiRangeOrder[at] = r;
	}
	let r: int32 = 0;
	while (r < count) {
		const from: int32 = ranges[uiRangeOrder[r] * 2];
		let to: int32 = ranges[uiRangeOrder[r] * 2 + 1];
		r++;
		while (r < count && ranges[uiRangeOrder[r] * 2] <= to + UI_RANGE_MERGE_GAP) {
			to = Math.max(to, ranges[uiRangeOrder[r] * 2 + 1]);
			r++;
		}
		to = Math.min(to, uiCount);
		if (from >= to) { continue; }
		const words = uiInstances[from * UI_WORDS..to * UI_WORDS];
		if (doorUpdateBufferRangeOf(l.buf[LIST_UI], (from * UI_STRIDE) as int64, words) == 0) { return false; }
		uploadCount++;
		uploadBytes += (to - from) * UI_STRIDE;
	}
	return true;
}

// A retained list keeps its slot stream in its own buffer and rewrites it only when the slots
// differ from the ones it holds, so a clean frame uploads nothing.
function writeListSlots(l: DisplayList, sprites: int32, stale: boolean): boolean {
	let same: boolean = !stale && l.buf[LIST_SLOT] != 0 && (l.slots.length as int32) == sprites;
	for (let i: int32 = 0; same && i < sprites; i++) { same = l.slots[i] == slotScratch[i]; }
	if (!same) {
		if (!writeListBuffer(l, LIST_SLOT, slotScratch[0..sprites])) { return false; }
		l.slots.length = 0;
		for (let i: int32 = 0; i < sprites; i++) { l.slots.push(slotScratch[i]); }
	}
	srcSlot = l.buf[LIST_SLOT];
	srcSlotBase = 0;
	return true;
}

export function void2dReplayList(
	list: int32,
	screenCommands: Readonly<Span<float32>>, screenCommandCount: int32,
	targetCommands: Readonly<Span<float32>>, targetCommandCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	vertices: Readonly<Span<float32>>, vertexCount: int32, vertexDirtyNow: boolean,
	spriteInstances: Readonly<Span<float32>>, spriteCount: int32, spriteDirtyNow: boolean,
	uiInstances: Readonly<Span<uint32>>, uiCount: int32,
	uiRanges: Readonly<Span<int32>>, uiRangeCountNow: int32,
): boolean {
	const l: DisplayList = listAt(list);
	let vertexDirty: boolean = vertexDirtyNow;
	let spriteDirty: boolean = spriteDirtyNow;
	let uiRangeCount: int32 = uiRangeCountNow;
	if (l.stale) {
		vertexDirty = true;
		spriteDirty = true;
		uiRangeCount = -1;
	}
	const dirty: boolean = vertexDirty || spriteDirty || uiRangeCount != 0;
	if (dirty && l.updatedFrame == frameSerial) {
		l.stale = true;
		return void2dReplayTargets(
			screenCommands, screenCommandCount, targetCommands, targetCommandCount, effects, effectCount,
			blocks, scopes, scopeCount, vertices,
			vertexCount, spriteInstances, spriteCount, uiInstances, uiCount,
		);
	}
	frameUploaded = false;
	spriteInstanceCount = spriteCount;
	uiInstanceCount = uiCount;
	const slotBytes: int64 = planFrame(
		screenCommands, screenCommandCount, targetCommands, targetCommandCount, spriteCount,
	);
	if (slotBytes > 0 && !writeListSlots(l, spriteCount, l.stale)) {
		l.stale = true;
		droppedFrames++;
		return false;
	}
	uploadGlyphPages();
	if (vertexDirty && !writeListBuffer(l, LIST_VERTEX, vertices[0..vertexCount * VERTEX_FLOATS])) {
		l.stale = true;
		droppedFrames++;
		return false;
	}
	if (spriteDirty &&
		!writeListBuffer(l, LIST_SPRITE, spriteInstances[0..spriteCount * REC_SPRITE_FLOATS])) {
		l.stale = true;
		droppedFrames++;
		return false;
	}
	if (uiRangeCount != 0 && uiCount > 0) {
		const before: uint32 = l.buf[LIST_UI];
		const fits: boolean = ensureListBuffer(l, LIST_UI, uiCount * UI_STRIDE);
		const whole: boolean = uiRangeCount < 0 || l.buf[LIST_UI] != before || runningVulkan();
		if (!fits || !(whole
			? writeListBuffer(l, LIST_UI, uiInstances[0..uiCount * UI_WORDS])
			: writeUiRanges(l, uiInstances, uiRanges, uiRangeCount, uiCount))) {
			l.stale = true;
			droppedFrames++;
			return false;
		}
	}
	if (dirty) { l.updatedFrame = frameSerial; }
	l.stale = false;
	srcVertex = l.buf[LIST_VERTEX];
	srcSprite = l.buf[LIST_SPRITE];
	srcUi = l.buf[LIST_UI];
	srcVertexBase = 0;
	srcSpriteBase = 0;
	srcUiBase = 0;
	frameUploaded = true;
	if (targetCommandCount > 0) {
		runCommands(
			targetCommands, targetCommandCount, targetPlan, 0, effects, effectCount, blocks, scopes,
			scopeCount, vertices, spriteInstances, uiInstances, 0.0, 0.0,
		);
	}
	return true;
}

export function void2dReplay(
	commands: Readonly<Span<float32>>, commandCount: int32, first: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	vertices: Readonly<Span<float32>>,
	spriteInstances: Readonly<Span<float32>>,
	uiInstances: Readonly<Span<uint32>>,
	fbW: float32, fbH: float32,
): void {
	if (commandCount <= 0 || !frameUploaded) { return; }
	runCommands(
		commands, commandCount, screenPlan, first, effects, effectCount, blocks, scopes, scopeCount,
		vertices, spriteInstances, uiInstances, fbW, fbH,
	);
}

function flag(on: boolean): float32 {
	return on ? 1.0 : 0.0;
}

function vec4At(values: Readonly<Span<float32>>, at: int32): Vec4f {
	return vec4f(values[at], values[at + 1], values[at + 2], values[at + 3]);
}

const NO_RAMP_STOPS: Vec4f[4] = [vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0)];
const NO_RAMP_COLORS: Vec4f[16] = [
	vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0),
	vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0),
];

function rampStopsAt(values: Readonly<Span<float32>>, at: int32): Vec4f[4] {
	let out: Vec4f[4] = NO_RAMP_STOPS;
	for (let i: int32 = 0; i < 4; i++) { out[i] = vec4At(values, at + i * 4); }
	return out;
}

function rampColorsAt(values: Readonly<Span<float32>>, at: int32): Vec4f[16] {
	let out: Vec4f[16] = NO_RAMP_COLORS;
	for (let i: int32 = 0; i < 16; i++) { out[i] = vec4At(values, at + i * 4); }
	return out;
}

function scaledVec4At(values: Readonly<Span<float32>>, at: int32, scale: float32): Vec4f {
	return vec4f(
		values[at] * scale, values[at + 1] * scale, values[at + 2] * scale, values[at + 3] * scale,
	);
}

function matrixAt(values: Readonly<Span<float32>>, at: int32): Mat4x4f {
	return mat4x4f(
		vec4At(values, at), vec4At(values, at + 4), vec4At(values, at + 8), vec4At(values, at + 12),
	);
}

function shiftOf(scopes: Readonly<Span<float32>>, scope: int32): Vec4f {
	return scope >= 0 ? vec4f(scopes[scope], scopes[scope + 1], 0.0, 0.0) : vec4f(0.0);
}

function pipelineChanged(pip: uint32): void {
	if (pip != lastPipeline) {
		doorApplyPipeline(pip);
		lastPipeline = pip;
		scissorApplied = false;
		paramsValid = false;
		fxValid = false;
		shaderBlockValid = false;
	}
}

function drawSpriteRun(
	cmd: Readonly<Span<float32>>, blend: int32, rt: boolean, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	cpuSprites: Readonly<Span<float32>>, blocks: Readonly<Span<float32>>,
): void {
	const count: int32 = field(cmd, CMD_INSTANCE_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_SPRITE, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	applyBindings(
		unitQuad, srcSprite, 0, srcSpriteBase,
		VIEW_SLOT, view, SAMPLER_SLOT, samplers[samplerOf(cmd)], unitQuadIndices, cmd, program, blocks,
	);
	applySpriteState(cmd, view, fbW, fbH, scopes, scopeCount);
	applyShaderBlock(cmd, program, blocks);
	doorDraw(0, 6, count, field(cmd, CMD_INSTANCE_OFFSET));
	drawCallCount++;
	when (voidProfiler) {
		frameSpriteInstances += count;
		coverSpriteRun(cmd, count, blend, fbW, fbH, scopes, scopeCount, cpuSprites);
	}
}

// Commands first..last of `commands` as one spriteMulti draw over `plan`'s views at `at`, the
// group's table; unused slots repeat its first view, because every slot the program declares is
// bound.
function drawSpriteGroup(
	commands: Readonly<Span<float32>>, first: int32, last: int32, plan: JoinPlan, at: int32,
	blend: int32, rt: boolean, fbW: float32, fbH: float32, scopes: Readonly<Span<float32>>,
	scopeCount: int32, cpuSprites: Readonly<Span<float32>>, blocks: Readonly<Span<float32>>,
): void {
	const cmd: Readonly<Span<float32>> = commands[first * COMMAND_FLOATS..(first + 1) * COMMAND_FLOATS];
	const offset: int32 = field(cmd, CMD_INSTANCE_OFFSET);
	let count: int32 = 0;
	for (let c: int32 = first; c <= last; c++) {
		count += field(commands[c * COMMAND_FLOATS..(c + 1) * COMMAND_FLOATS], CMD_INSTANCE_COUNT);
	}
	if (count <= 0) { return; }
	if (srcSlot == 0) { fail("void2d: a joined sprite run reached the replay with no slot stream"); }
	const program: int32 = commandProgram(PROGRAM_SPRITE_MULTI, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	while ((bindWords.length as int32) < DOOR_BINDING_LENGTH) { bindWords.push(0); }
	for (let i: int32 = 0; i < DOOR_BINDING_LENGTH; i++) { bindWords[i] = 0; }
	bindOffsets[0] = srcSlotBase;
	bindOffsets[1] = srcSpriteBase;
	bindWords[0] = srcSlot;
	bindWords[1] = srcSprite;
	const n: int32 = plan.tableCount[at];
	const table: int32 = plan.tableAt[at];
	for (let k: int32 = 0; k < SPRITE_MULTI_SLOTS; k++) {
		bindWords[DOOR_BINDING_VIEW + k] = plan.views[table + (k < n ? k : 0)];
	}
	bindWords[DOOR_BINDING_SAMPLER + SAMPLER_SLOT] = samplers[samplerOf(cmd)];
	writeAppTextures(bindWords, cmd, program, blocks);
	doorApplyBindings(bindWords[0..DOOR_BINDING_LENGTH], bindOffsets[0..2]);
	applySpriteState(cmd, plan.views[table], fbW, fbH, scopes, scopeCount);
	applyShaderBlock(cmd, program, blocks);
	doorDraw(0, 6, count, offset);
	drawCallCount++;
	when (voidProfiler) {
		frameSpriteInstances += count;
		for (let c: int32 = first; c <= last; c++) {
			const member: Readonly<Span<float32>> = commands[c * COMMAND_FLOATS..(c + 1) * COMMAND_FLOATS];
			coverSpriteRun(member, field(member, CMD_INSTANCE_COUNT), blend, fbW, fbH, scopes,
				scopeCount, cpuSprites);
		}
	}
}

function applySpriteState(
	cmd: Readonly<Span<float32>>, view: uint32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
): void {
	if (!scissorApplied) {
		applyScissor(cmd, scopes, scopeCount, fbW, fbH);
		scissorApplied = true;
	}
	if (drawsLikeLast(cmd, view)) { return; }
	const scale: float32 = deviceScaleOf(cmd, dpiScale);
	const params: SpriteParams = {
		viewport: vec4f(
			fbW, fbH, flag(sampledTarget(view) && !originTopLeft),
			flag(premultipliedSource(cmd)),
		),
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(scopes, scopeAt(cmd, scopeCount, scopes.length > 0)),
	};
	writeUniform<SpriteParams>(spriteParams, 0, params);
	if (!paramsValid || !sameFloats(spriteParams, lastSpriteParams)) {
		doorApplyUniformsOf(PARAMS_SLOT, spriteParams[0..SPRITE_PARAMS_FLOATS]);
		copyFloats(lastSpriteParams, 0, spriteParams, 0, spriteParams.length as int32);
		paramsValid = true;
	}
	keepDrawn(cmd, view);
}

function drawsLikeLast(
	cmd: Readonly<Span<float32>>, view: uint32, effects: Readonly<Span<float32>> = [],
): boolean {
	if (!paramsValid || view != drawnView || !sameBits(cmd[CMD_SAMPLER], drawnState[CMD_SAMPLER]) ||
		!sameBits(cmd[CMD_RT_MODE], drawnState[CMD_RT_MODE])) {
		return false;
	}
	const rest: int32 = COMMAND_FLOATS - CMD_CLIP_U_X;
	if (!floatsMatch(cmd, CMD_CLIP_U_X, drawnState, CMD_CLIP_U_X, rest)) { return false; }
	return sameEffect(effects, field(cmd, CMD_EFFECT), field(drawnState, CMD_EFFECT));
}

// Nodes that ask for one effect each record a row of it.
function sameEffect(effects: Readonly<Span<float32>>, a: int32, b: int32): boolean {
	if (a == b) { return true; }
	if (a < 0 || b < 0 || (Math.max(a, b) + 1) * EFFECT_FLOATS > (effects.length as int32)) { return false; }
	return floatsMatch(effects, a * EFFECT_FLOATS, effects, b * EFFECT_FLOATS, EFFECT_FLOATS);
}

function keepDrawn(cmd: Readonly<Span<float32>>, view: uint32): void {
	drawnView = view;
	copyFloats(drawnState, 0, cmd, 0, cmd.length as int32);
}

function applyUiState(
	cmd: Readonly<Span<float32>>, view: uint32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32, effects: Readonly<Span<float32>>,
	effectCount: int32,
): void {
	const scale: float32 = deviceScaleOf(cmd, dpiScale);
	const params: UiParams = {
		viewport: vec4f(fbW, fbH, flag(sampledTarget(view) && !originTopLeft), scale),
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(scopes, scopeAt(cmd, scopeCount, scopes.length > 0)),
	};
	writeUniform<UiParams>(uiParams, 0, params);
	if (!paramsValid || !sameFloats(uiParams, lastUiParams)) {
		doorApplyUniformsOf(PARAMS_SLOT, uiParams[0..UI_PARAMS_FLOATS]);
		copyFloats(lastUiParams, 0, uiParams, 0, uiParams.length as int32);
		paramsValid = true;
	}
	const effectIndex: int32 = field(cmd, CMD_EFFECT);
	const hasFx: boolean = effectIndex >= 0 && effectIndex < effectCount;
	const at: int32 = effectIndex * EFFECT_FLOATS;
	const zero: Vec4f = vec4f(0.0);
	const fx: UiEffect = {
		gammaRatios: vec4At(textGamma[0..4], 0),
		textParams: vec4f(textContrast, 0.0, 0.0, 0.0),
		colorMatrix: hasFx ? matrixAt(effects, at) : mat4x4f(zero, zero, zero, zero),
		colorAdd: hasFx ? vec4At(effects, at + 16) : zero,
		colorKey: hasFx ? vec4At(effects, at + 20) : zero,
		effectParams: vec4f(flag(hasFx), 0.0, 0.0, 0.0),
	};
	writeUniform<UiEffect>(uiFx, 0, fx);
	if (!fxValid || !sameFloats(uiFx, lastUiFx)) {
		doorApplyUniformsOf(EFFECT_SLOT, uiFx[0..UI_EFFECT_FLOATS]);
		copyFloats(lastUiFx, 0, uiFx, 0, uiFx.length as int32);
		fxValid = true;
	}
	keepDrawn(cmd, view);
}

function drawUiRun(
	cmd: Readonly<Span<float32>>, blend: int32, rt: boolean, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, cpuUi: Readonly<Span<uint32>>,
	blocks: Readonly<Span<float32>>,
): void {
	const count: int32 = field(cmd, CMD_INSTANCE_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_UI, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	applyBindings(
		unitQuad, srcUi, 0, srcUiBase,
		VIEW_SLOT, view, SAMPLER_SLOT, samplers[samplerOf(cmd)], unitQuadIndices, cmd, program, blocks,
	);
	if (!scissorApplied) {
		applyScissor(cmd, scopes, scopeCount, fbW, fbH);
		scissorApplied = true;
	}
	if (!drawsLikeLast(cmd, view, effects)) {
		applyUiState(cmd, view, fbW, fbH, scopes, scopeCount, effects, effectCount);
	}
	applyShaderBlock(cmd, program, blocks);
	doorDraw(0, 6, count, field(cmd, CMD_INSTANCE_OFFSET));
	drawCallCount++;
	when (voidProfiler) {
		frameUiInstances += count;
		coverUiRun(cmd, count, blend, fbW, fbH, scopes, scopeCount, cpuUi);
	}
}

function sameBits(a: float32, b: float32): boolean {
	return floatBits(a) == floatBits(b);
}

function sameFloats(a: float32[], b: float32[]): boolean {
	return floatsMatch(a, 0, b, 0, a.length as int32);
}

function identityMatrix(effects: Readonly<Span<float32>>, at: int32): boolean {
	for (let i: int32 = 0; i < 16; i++) {
		const expected: uint32 = i % 5 == 0 ? ONE_BITS : 0;
		if (floatBits(effects[at + i]) != expected) { return false; }
	}
	return true;
}

function applyVertexState(
	cmd: Readonly<Span<float32>>, view: uint32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32, effects: Readonly<Span<float32>>,
	effectCount: int32,
): void {
	const effectIndex: int32 = field(cmd, CMD_EFFECT);
	const hasFx: boolean = effectIndex >= 0 && effectIndex < effectCount;
	const fx: int32 = effectIndex * EFFECT_FLOATS;
	const addR: float32 = hasFx ? effects[fx + 16] : 0.0;
	const addG: float32 = hasFx ? effects[fx + 17] : 0.0;
	const addB: float32 = hasFx ? effects[fx + 18] : 0.0;
	const addA: float32 = hasFx ? effects[fx + 19] : 0.0;

	const isRT: boolean = sampledTarget(view);
	const noEffect: boolean = (!hasFx || identityMatrix(effects, fx)) && addR == 0.0 && addG == 0.0 &&
		addB == 0.0 && addA == 0.0 && (!hasFx || effects[fx + 23] <= 0.5);
	const premultiplied: boolean = premultipliedSource(cmd);
	const scale: float32 = deviceScaleOf(cmd, dpiScale);
	const m: Homography2D = commandHomography(cmd, 0);
	const params: BatchParams = {
		viewport: vec4f(
			fbW, fbH, flag(isRT && !originTopLeft), flag(premultiplied && noEffect),
		),
		model0: vec4f(m.a, m.b, m.c, m.d),
		model1: vec4f(m.tx, m.ty, glyphPageViewMode(view), scale),
		globalColor: vec4f(1.0),
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(scopes, scopeAt(cmd, scopeCount, scopes.length > 0)),
		projective: vec4f(m.g, m.h, m.i, 0.0),
	};
	writeUniform<BatchParams>(vertexParams, 0, params);
	if (!paramsValid || !sameFloats(vertexParams, lastVertexParams)) {
		doorApplyUniformsOf(PARAMS_SLOT, vertexParams[0..BATCH_PARAMS_FLOATS]);
		copyFloats(lastVertexParams, 0, vertexParams, 0, vertexParams.length as int32);
		paramsValid = true;
	}

	const zero: Vec4f = vec4f(0.0);
	const effect: BatchEffect = {
		colorMatrix: hasFx ? matrixAt(effects, fx) : mat4x4f(
			vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0), vec4f(0.0, 0.0, 1.0, 0.0),
			vec4f(0.0, 0.0, 0.0, 1.0),
		),
		colorAdd: vec4f(addR, addG, addB, addA),
		colorKey: hasFx ? vec4At(effects, fx + 20) : zero,
		gradientMeta: hasFx ? vec4At(effects, fx + 24) : zero,
		gradientParams: hasFx ? vec4At(effects, fx + 28) : zero,
		gradientColor0: hasFx ? vec4At(effects, fx + 32) : zero,
		gradientColor1: hasFx ? vec4At(effects, fx + 36) : zero,
		gradientColor2: hasFx ? vec4At(effects, fx + 40) : zero,
		gammaRatios: vec4At(textGamma[0..4], 0),
		textParams: vec4f(textContrast, 0.0, 0.0, 0.0),
		sourceParams: vec4f(flag(premultiplied && !noEffect), 0.0, 0.0, 0.0),
		gradientStops: hasFx ? rampStopsAt(effects, fx + EFFECT_GRADIENT_STOPS) : NO_RAMP_STOPS,
		gradientRamp: hasFx ? rampColorsAt(effects, fx + EFFECT_GRADIENT_RAMP) : NO_RAMP_COLORS,
	};
	writeUniform<BatchEffect>(vertexFx, 0, effect);
	if (!fxValid || !sameFloats(vertexFx, lastVertexFx)) {
		doorApplyUniformsOf(EFFECT_SLOT, vertexFx[0..BATCH_EFFECT_FLOATS]);
		copyFloats(lastVertexFx, 0, vertexFx, 0, vertexFx.length as int32);
		fxValid = true;
	}
	keepDrawn(cmd, view);
}

function drawVertexRun(
	cmd: Readonly<Span<float32>>, blend: int32, rt: boolean, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, cpuVertices: Readonly<Span<float32>>,
	blocks: Readonly<Span<float32>>,
): void {
	const count: int32 = field(cmd, CMD_VERTEX_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_VERTEX, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	applyBindings(
		srcVertex, 0, srcVertexBase, 0,
		VIEW_SLOT, view, SAMPLER_SLOT, samplers[samplerOf(cmd)], 0, cmd, program, blocks,
	);
	if (!scissorApplied) {
		applyScissor(cmd, scopes, scopeCount, fbW, fbH);
		scissorApplied = true;
	}
	if (!drawsLikeLast(cmd, view, effects)) {
		applyVertexState(cmd, view, fbW, fbH, scopes, scopeCount, effects, effectCount);
	}
	applyShaderBlock(cmd, program, blocks);

	doorDraw(field(cmd, CMD_VERTEX_OFFSET), count, 1);
	drawCallCount++;
	when (voidProfiler) {
		coverVertexRun(cmd, count, blend, view, fbW, fbH, scopes, scopeCount, cpuVertices);
	}
}

function resetBound(): void {
	lastPipeline = 0;
	paramsValid = false;
	fxValid = false;
	shaderBlockValid = false;
	scissorApplied = false;
}

function runCommands(
	commands: Readonly<Span<float32>>, commandCount: int32, plan: JoinPlan, first: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	cpuVertices: Readonly<Span<float32>>,
	cpuSprites: Readonly<Span<float32>>,
	cpuUi: Readonly<Span<uint32>>,
	startW: float32, startH: float32,
): void {
	let fbW: float32 = startW;
	let fbH: float32 = startH;
	let sizeStack: float32[16] = [
		0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
	];
	let sizeDepth: int32 = 0;
	const baseTarget: boolean = doorPassState() == TARGET_PASS;
	when (voidProfiler) {
		swapchainPass = !baseTarget;
		if (swapchainPass && fbW > 0.0 && fbH > 0.0) {
			swapchainPixels = scissorMax(fbW, dpiScale) * scissorMax(fbH, dpiScale);
		}
	}
	resetBound();
	let lastScope: int32 = NO_SCOPE;
	for (let i: int32 = 0; i < commandCount; i++) {
		const cmd: Readonly<Span<float32>> = commands[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS];
		const kind: int32 = field(cmd, CMD_KIND);
		const scope: int32 = field(cmd, CMD_SCOPE);
		if (scope != lastScope) {
			lastScope = scope;
			scissorApplied = false;
		}
		if (kind == KIND_SCISSOR) {
			applyScissor(cmd, scopes, scopeCount, fbW, fbH);
			scissorApplied = true;
			continue;
		}
		if (kind == KIND_BLUR) {
			void2dBlur(commandViewOf(cmd), cmd[CMD_ARG0], cmd[CMD_ARG1], field(cmd, CMD_BLEND));
			resetBound();
			continue;
		}
		if (kind == KIND_TARGET_BEGIN) {
			if (sizeDepth >= MAX_TARGET_DEPTH) {
				fail(
					`void2d: a target list nested ${sizeDepth + 1} deep at replay, where its blocks ` +
					"are flat",
				);
			}
			sizeStack[sizeDepth * 2] = fbW;
			sizeStack[sizeDepth * 2 + 1] = fbH;
			sizeDepth++;
			fbW = cmd[CMD_ARG0];
			fbH = cmd[CMD_ARG1];
			when (voidProfiler) { swapchainPass = false; }
			doorBeginColorPass(
				commandViewOf(cmd), cmd[CMD_CLEAR_R], cmd[CMD_CLEAR_R + 1], cmd[CMD_CLEAR_R + 2],
				cmd[CMD_CLEAR_R + 3],
			);
			resetBound();
			continue;
		}
		if (kind == KIND_TARGET_END) {
			doorEndPass();
			if (sizeDepth > 0) {
				sizeDepth--;
				fbW = sizeStack[sizeDepth * 2];
				fbH = sizeStack[sizeDepth * 2 + 1];
			}
			when (voidProfiler) { swapchainPass = sizeDepth == 0 && !baseTarget; }
			resetBound();
			continue;
		}
		if (kind != KIND_DRAW) { continue; }

		const blend: int32 = field(cmd, CMD_BLEND);
		let view: uint32 = commandViewOf(cmd);
		if (view == 0) { view = whiteView; }
		const rt: boolean = baseTarget || cmd[CMD_RT_MODE] != 0.0;
		const pipeline: int32 = field(cmd, CMD_PIPELINE);
		if (pipeline == PIPELINE_SPRITE) {
			const at: int32 = first + i;
			if (at >= (plan.tableCount.length as int32)) {
				fail(`void2d: replay reached command ${at}, past the ${plan.tableCount.length} the frame planned`);
			}
			if (plan.tableCount[at] > 0) {
				const last: int32 = Math.min(plan.end[at] - first, commandCount - 1);
				drawSpriteGroup(
					commands, i, last, plan, at, blend, rt, fbW, fbH, scopes, scopeCount, cpuSprites,
					blocks,
				);
				i = last;
				continue;
			}
			drawSpriteRun(cmd, blend, rt, view, fbW, fbH, scopes, scopeCount, cpuSprites, blocks);
			continue;
		}
		if (pipeline == PIPELINE_UI) {
			drawUiRun(
				cmd, blend, rt, view, fbW, fbH, scopes, scopeCount, effects, effectCount, cpuUi, blocks,
			);
			continue;
		}
		drawVertexRun(
			cmd, blend, rt, view, fbW, fbH, scopes, scopeCount, effects, effectCount, cpuVertices,
			blocks,
		);
	}
}
