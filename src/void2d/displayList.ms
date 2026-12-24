// The display list: the flat POD stream the tree walk writes and the GPU replays.
//
// Nothing here touches the GPU. `draw.ms` records into these two arrays while the tree is
// walked, and `batcher.c` replays them once, at the end of the bracket. That is the whole
// point of the layer: a frame becomes data, so every claim in VOID2D.md "Frame shape" and
// "Order and batching" — painter's order, one upload per bracket, what broke a batch, what
// a culled subtree contributed — is a statement about an array that can be asserted with no
// GPU at all (docs/TESTING.md "T1").
//
// The streams:
//   - `points`, 8 floats per vertex (x y u v r g b a) in WORLD space, each stored once, and
//     `indices`, the points a triangle list draws, as h2d.Graphics keeps them (Graphics.hx:33).
//     A command, a lane and a node's range count the indices, "vertices" in their names.
//   - `uiInstances` and `spriteInstances`, P2's two instance streams, in LOCAL space with the
//     affine carried per instance — which is what lets the SDF be re-derived in local space
//     and survive rotation. Separate rather than one wide record, because guardrail 8 says a
//     sprite must not pay for the UI pipeline, and 31 words to record 16 is paying.
//   - `commands`, COMMAND_FLOATS floats per command, fixed width. A fixed width costs a few
//     zero fields on a scissor and buys an index that is arithmetic rather than a scan —
//     and a snapshot whose lines are all the same shape.
//
// The colour pipeline (a 4x4 matrix, an add and a chroma key: 24 floats) is the bulk of a
// command and is the identity almost everywhere, so it lives in its own table and a command
// carries an index into it, or NO_EFFECT. The active rotated clip adds two projection
// intervals, a rounded Mask its own frame and four corner radii; axis-aligned clips stay in
// the hardware scissor.

import { Bounds2D, Color, Transform2D, rgba } from "./types";
import { overlap } from "./boxInterior";
import { Homography2D, identityHomography } from "./homography";
import { Mat4 } from "../math/math3d";
import { NO_COLOR_MATRIX, writeColorMatrix, readColorMatrix } from "./effect";
import { BlendMode } from "../gpu/state";
import "./face";
import { zeroFlags } from "./zeros";
import {
	COMMAND_FLOATS,
	commandViewOf,
	CMD_KIND,
	CMD_BREAK,
	CMD_VERTEX_OFFSET,
	CMD_VERTEX_COUNT,
	CMD_VIEW,
	CMD_BLEND,
	CMD_SAMPLER,
	SAMPLER_COUNT,
	CMD_EFFECT,
	CMD_CLIP_X,
	CMD_CLIP_Y,
	CMD_CLIP_W,
	CMD_CLIP_H,
	CMD_ARG0,
	CMD_ARG1,
	CMD_SHADER,
	CMD_SHADER_BLOCK,
	NO_SHADER,
	CMD_RT_MODE,
	CMD_CLEAR_R,
	CMD_CLEAR_G,
	CMD_CLEAR_B,
	CMD_CLEAR_A,
	CMD_PIPELINE,
	CMD_INSTANCE_OFFSET,
	CMD_INSTANCE_COUNT,
	CMD_CLIP_U_X,
	CMD_CLIP_U_Y,
	CMD_CLIP_U_MIN,
	CMD_CLIP_U_MAX,
	CMD_CLIP_V_X,
	CMD_CLIP_V_Y,
	CMD_CLIP_V_MIN,
	CMD_CLIP_V_MAX,
	CMD_VIEW_HIGH,
	CMD_SCOPE,
	CMD_CLIP_ROUND_U,
	CMD_CLIP_ROUND_V,
	CMD_CLIP_RADII,
	CMD_HOMOGRAPHY,
	SCOPE_FLOATS,
	NO_SCOPE,
} from "./commandFields";
export * from "./commandFields";
import { InstanceMode, UI_PARAM_MODE, UiInstance, packChannel } from "./instance";
import { floatBits, floatOfBits } from "./floatBits";
import { copyFloats, copyWords, floatsMatch } from "./wordCopy";
import { scissorMin, scissorMax } from "./coverage";
import {
	UI_STRIDE, SPRITE_STRIDE,
	WORD_UI_PARAMS0, WORD_UI_COLOR_FILL, UI_WORDS, REC_SPRITE_AFFINE, REC_SPRITE_ORIGIN_SIZE, REC_SPRITE_UV,
	REC_SPRITE_COLOR,
	REC_SPRITE_FLOATS,
} from "./instanceLayout";

export enum CommandKind {
	Draw,
	Scissor,
	Blur,
	// A render-target pass. These never appear in the swapchain list: a closed target block
	// is moved out of it into `targetCommands`, so the replay opens every target pass before
	// the swapchain pass and no pass is ever nested inside another (sokol asserts on that).
	TargetBegin,
	TargetEnd,
}

// Why this command could not join the one before it. Recorded so a T1 snapshot names its
// own cause: `break: view` is a finding, `break: 300 times` is a mystery.
export enum BreakReason {
	First,
	View,
	Blend,
	Sampler,
	Effect,
	Clip,
	Barrier,
	// P2: the run changed pipeline. A sprite run and a vertex run read different streams
	// and bind different programs, so they can never be one draw - and a T1 snapshot that
	// says `break: pipeline` names that, instead of leaving a count to be explained.
	Pipeline,
	Shader,
	Projection,
}

export const EFFECT_FLOATS: int32 = 124;
export const SHADER_BLOCK_FLOATS: int32 = 64;
export const MAX_APP_TEXTURES: int32 = 4;
export const SHADER_TEXTURE_FLOATS: int32 = 3;

export struct AppTexture {
	view: uint32;
	sampler: int32;
}

let noJoinShaders: Vec<boolean> = [];

export function refuseSpriteJoin(shader: int32): void {
	while ((noJoinShaders.length as int32) <= shader) { noJoinShaders.push(false); }
	noJoinShaders[shader] = true;
}
export const VERTEX_FLOATS: int32 = 8;
export const NO_EFFECT: int32 = -1;
const NO_WATCHED_ROW: int32 = -1;

export const EFFECT_GRADIENT_META: int32 = 24;
export const EFFECT_GRADIENT_PARAMS: int32 = 28;
export const EFFECT_GRADIENT_COLOR0: int32 = 32;
export const EFFECT_GRADIENT_COLOR1: int32 = 36;
export const EFFECT_GRADIENT_COLOR2: int32 = 40;
export const EFFECT_GRADIENT_STOPS: int32 = 44;
export const EFFECT_GRADIENT_RAMP: int32 = 60;
export const GRADIENT_MAX_STOPS: int32 = 16;
export const GRADIENT_RAMP_FLOATS: int32 = GRADIENT_MAX_STOPS * 5;

export enum Pipeline {
	Vertex,
	Sprite,
	Ui,
}

export enum Program2D {
	Vertex,
	Sprite,
	Ui,
	Blur,
	SpriteMulti,
	VertexPlain,
	SpritePlain,
	UiPlain,
	SpriteMultiPlain,
	VertexProjective,
}

export const PROGRAMS_2D: int32 = (Program2D.VertexProjective as int32) + 1;
export const BLEND_MODES: int32 = (BlendMode.Min as int32) + 1;
export const PIPELINE_SLOTS: int32 = PROGRAMS_2D * 2 * BLEND_MODES;

let wantedPipelines: Vec<boolean> = zeroFlags(PIPELINE_SLOTS);

export function pipelineSlot(program: int32, target: int32, blend: int32): int32 {
	return (program * 2 + target) * BLEND_MODES + blend;
}

export function shaderPipelineSlot(
	shader: int32, program: int32, target: int32, blend: int32,
): int32 {
	return shader * PIPELINE_SLOTS + pipelineSlot(program, target, blend);
}

export function commandPipelineSlot(
	program: int32, cmds: Readonly<Span<float32>>, base: int32, target: int32,
): int32 {
	return shaderPipelineSlot(cmds[base + CMD_SHADER] as int32,
		commandProgram(program, cmds, base), target, cmds[base + CMD_BLEND] as int32);
}

export function wantedPipelineSlots(): int32 { return wantedPipelines.length as int32; }

export function pipelineWanted(slot: int32): boolean { return wantedPipelines[slot]; }

export function wantPipelineSlot(slot: int32): void {
	while ((wantedPipelines.length as int32) <= slot) { wantedPipelines.push(false); }
	wantedPipelines[slot] = true;
}

function wantPipeline(program: Program2D, base: int32): void {
	const target: int32 = activeContext.renderTargetScale != 0.0 ? 1 : 0;
	wantPipelineSlot(commandPipelineSlot(program as int32, activeContext.commands, base, target));
}

// A draw whose clip radii are all zero has no rounded mask, so it takes the program without the
// rounded clip. The radii are the command's own, so a switch between the two programs happens
// only where the clip already differs and breaks the run.
export function commandProgram(program: int32, cmds: Readonly<Span<float32>>, base: int32): int32 {
	if (program == (Program2D.Vertex as int32) && commandProjective(cmds, base)) {
		return Program2D.VertexProjective as int32;
	}
	const r: int32 = base + CMD_CLIP_RADII;
	if (cmds[r] > 0.0 || cmds[r + 1] > 0.0 || cmds[r + 2] > 0.0 || cmds[r + 3] > 0.0) {
		return program;
	}
	return match (program as Program2D) {
		Program2D.Vertex => Program2D.VertexPlain as int32,
		Program2D.Sprite => Program2D.SpritePlain as int32,
		Program2D.Ui => Program2D.UiPlain as int32,
		Program2D.SpriteMulti => Program2D.SpriteMultiPlain as int32,
		Program2D.Blur => program,
		Program2D.VertexPlain => program,
		Program2D.SpritePlain => program,
		Program2D.UiPlain => program,
		Program2D.SpriteMultiPlain => program,
		Program2D.VertexProjective => program,
	};
}

export function commandProjective(cmds: Readonly<Span<float32>>, base: int32): boolean {
	return cmds[base + CMD_HOMOGRAPHY + 6] != 0.0 || cmds[base + CMD_HOMOGRAPHY + 7] != 0.0;
}

export function commandHomography(cmds: Readonly<Span<float32>>, base: int32): Homography2D {
	if (!commandProjective(cmds, base)) { return identityHomography(); }
	const at: int32 = base + CMD_HOMOGRAPHY;
	return {
		a: cmds[at], b: cmds[at + 1], c: cmds[at + 2], d: cmds[at + 3], tx: cmds[at + 4],
		ty: cmds[at + 5], g: cmds[at + 6], h: cmds[at + 7], i: cmds[at + 8],
	};
}

// A rounded Mask in its own frame: a world point P sits at (dot(P, (ux, uy)) - uOffset,
// dot(P, (vx, vy)) - vOffset) from the shape's centre, in the Mask's local units times its
// geometric-mean world scale, the units the UI box's SDF is antialiased in. Zero radii: no shape.
export struct RoundClip {
	ux: float32;
	uy: float32;
	uOffset: float32;
	uHalf: float32;
	vx: float32;
	vy: float32;
	vOffset: float32;
	vHalf: float32;
	topLeft: float32;
	topRight: float32;
	bottomRight: float32;
	bottomLeft: float32;
}

export const NO_ROUND_CLIP: RoundClip = {
	ux: 0.0, uy: 0.0, uOffset: 0.0, uHalf: 0.0,
	vx: 0.0, vy: 0.0, vOffset: 0.0, vHalf: 0.0,
	topLeft: 0.0, topRight: 0.0, bottomRight: 0.0, bottomLeft: 0.0,
};

export struct Clip {
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	ux: float32;
	uy: float32;
	uMin: float32;
	uMax: float32;
	vx: float32;
	vy: float32;
	vMin: float32;
	vMax: float32;
	round: RoundClip;
}

export const NO_CLIP: Clip = {
	x: 0.0, y: 0.0, w: 0.0, h: 0.0,
	ux: 0.0, uy: 0.0, uMin: 0.0, uMax: 0.0,
	vx: 0.0, vy: 0.0, vMin: 0.0, vMax: 0.0,
	round: NO_ROUND_CLIP,
};

export const EMPTY_CLIP: Clip = { ...NO_CLIP, w: -1.0, h: -1.0 };

export struct MaskClip {
	x0: float32;
	y0: float32;
	x1: float32;
	y1: float32;
	ux: float32;
	uy: float32;
	uMin: float32;
	uMax: float32;
	vx: float32;
	vy: float32;
	vMin: float32;
	vMax: float32;
	round: RoundClip;
}

export const NO_MASK_CLIP: MaskClip = {
	x0: 0.0, y0: 0.0, x1: 0.0, y1: 0.0,
	ux: 0.0, uy: 0.0, uMin: 0.0, uMax: 0.0,
	vx: 0.0, vy: 0.0, vMin: 0.0, vMax: 0.0,
	round: NO_ROUND_CLIP,
};

export const NO_MASK: int32 = -1;
export const NO_REPAINT: int32 = -1;

export enum PaintState {
	Unpainted,
	Painted,
	InTarget,
	InLanes,
}

export struct PaintIndex {
	commands: int32;
	effects: int32;
	blocks: int32;
	points: int32;
	vertices: int32;
	uiInstances: int32;
	spriteInstances: int32;
	runOpen: boolean;
	runStart: int32;
	pipeline: Pipeline;
	reason: BreakReason;
	view: uint32;
	blend: BlendMode;
	sampler: int32;
	effect: int32;
	shader: int32;
	block: int32;
	mask: int32;
	scope: int32;
}

export struct ScopeRecord {
	row: int32;
	parent: int32;
	scale: float32;
	dx: float32;
	dy: float32;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
}

export const NO_PAINT: PaintIndex = {
	commands: 0, effects: 0, blocks: 0, points: 0, vertices: 0, uiInstances: 0, spriteInstances: 0,
	runOpen: false, runStart: 0, pipeline: Pipeline.Vertex, reason: BreakReason.First, view: 0,
	blend: BlendMode.Alpha, sampler: 0, effect: NO_EFFECT, shader: NO_SHADER, block: 0,
	mask: NO_MASK,
	scope: NO_SCOPE,
};

const TARGET_DEPTH_RESERVED: int32 = 8;
export const SAVED_RUN_FLOATS: int32 = 5;

export interface DrawContext2D {
	id: int32;
	commands: Vec<float32>;
	effects: Vec<float32>;
	blocks: Vec<float32>;
	points: Vec<float32>;
	indices: Vec<uint32>;
	uiInstances: Vec<uint32>;
	spriteInstances: Vec<float32>;
	targetCommands: Vec<float32>;
	commandTotal: int32;
	targetCommandTotal: int32;
	effectTotal: int32;
	blockTotal: int32;
	pointTotal: int32;
	vertexTotal: int32;
	uiInstanceTotal: int32;
	spriteInstanceTotal: int32;
	targetMarks: Vec<int32>;
	targetClipSaves: Vec<Clip>;
	targetClipRecordedSaves: Vec<boolean>;
	targetScaleSaves: Vec<float32>;
	targetDepthNow: int32;
	// The clip the replay is under. A scissor is a command, not a call, so the emitter tracks
	// what it last recorded and only records a change.
	clip: Clip;
	clipRecorded: boolean;
	renderTargetScale: float32;
	masks: Vec<MaskClip>;
	maskTotal: int32;
	paintStarts: Vec<PaintIndex>;
	paintEnds: Vec<PaintIndex>;
	paintStates: Vec<PaintState>;
	paintSerials: Vec<int32>;
	paintEnd: PaintIndex;
	painted: boolean;
	paintedW: float32;
	paintedH: float32;
	paintedDpi: float32;
	paintedSmooth: boolean;
	paintedGeneration: int32;
	paintedTextures: int32;
	paintedFonts: int32;
	targetsPending: boolean;
	uploadAll: boolean;
	dirtyVertices: boolean;
	dirtySprites: boolean;
	dirtyUi: Vec<int32>;
	dirtyUiTotal: int32;
	uiSkipped: int32;
	uiCopied: int32;
	resetSerial: int32;
	segmented: boolean;
	segmentStart: int32;
	limited: boolean;
	limit: PaintIndex;
	spill: PaintIndex;
	writesRefused: boolean;
	scopes: Vec<ScopeRecord>;
	scopeTotal: int32;
	scopeNow: int32;
	cameraScope: int32;
	scopeValues: Vec<float32>;
	targetScopeSaves: Vec<int32>;
	originX: float32;
	originY: float32;
	runStart: int32;
	runOpen: boolean;
	curPipeline: Pipeline;
	runReason: BreakReason;
	curView: uint32;
	curBlend: BlendMode;
	curSampler: int32;
	sceneSmooth: boolean;
	curEffect: int32;
	curShader: int32;
	curBlock: int32;
	curHomography: Homography2D;
	frameLive: boolean;
	fbW: float32;
	fbH: float32;
	frameDpi: float32;
	targetsFlushed: boolean;
	prepared: boolean;
	preparedFrame: uint32;
	screenCursor: int32;
	openingInstances: int32;
	openingPass: int64;
	savedView: Vec<uint32>;
	savedRun: Vec<float32>;
	savedSize: Vec<float32>;
	curMat: Mat4;
	curAdd: Color;
	curKey: Color;
	clipStack: Vec<MaskClip>;
	maskIndices: Vec<int32>;
	clipDepth: int32;
	laneRunWasOpen: boolean;
	scopeDepths: Vec<int32>;
	saved: Vec<float32>;
	savedUi: Vec<uint32>;
	sharedEffects: Vec<boolean>;
	sharedBlocks: Vec<boolean>;
	watchedRow: int32;
	watchedFloats: Vec<float32>;
	effectBase: int32;
	laneOrder: Vec<int32>;
	laneSourceOffsets: Vec<int32>;
	laneSourceCounts: Vec<int32>;
	laneOutputs: Vec<int32>;
	laneOffsets: Vec<int32>;
	laneOut: Vec<float32>;
	laneScratch: Vec<float32>;
	laneScratchUi: Vec<uint32>;
	laneBySprite: Vec<int32>;
	laneByUi: Vec<int32>;
	laneByVertex: Vec<int32>;
}

let serials: Vec<int32> = [];
let freeContextIds: Vec<int32> = [];

let contextIssuedHook: ((id: int32) => void) | null = null;

export function setContextIssuedHook(hook: (id: int32) => void): void { contextIssuedHook = hook; }
export function contextCount(): int32 { return serials.length as int32; }

// Each starts with one record's worth of zeros so that `arr[0]` is always in bounds: a
// frame that records no effect at all would otherwise index an empty array to take its
// address. Counts come from the `*Total` variables, never from `.length`, so the seed is
// invisible to every reader.
export function create(this typeof DrawContext2D): DrawContext2D {
	if ((freeContextIds.length as int32) > 0) { return DrawContext2D.twin(freeContextIds.pop()); }
	serials.push(0);
	const id: int32 = (serials.length as int32) - 1;
	if (contextIssuedHook != null) { contextIssuedHook(id); }
	return DrawContext2D.twin(id);
}

export function twin(this typeof DrawContext2D, id: int32): DrawContext2D {
	return {
		id: id,
		commands: new Array(COMMAND_FLOATS),
		effects: new Array(EFFECT_FLOATS),
		blocks: new Array(SHADER_BLOCK_FLOATS),
		points: new Array(VERTEX_FLOATS),
		indices: [],
		uiInstances: new Array(UI_WORDS),
		spriteInstances: new Array(REC_SPRITE_FLOATS),
		targetCommands: new Array(COMMAND_FLOATS),
		commandTotal: 0,
		targetCommandTotal: 0,
		effectTotal: 0,
		blockTotal: 0,
		pointTotal: 0,
		vertexTotal: 0,
		uiInstanceTotal: 0,
		spriteInstanceTotal: 0,
		targetMarks: new Array(TARGET_DEPTH_RESERVED),
		targetClipSaves: new Array(TARGET_DEPTH_RESERVED),
		targetClipRecordedSaves: new Array(TARGET_DEPTH_RESERVED),
		targetScaleSaves: new Array(TARGET_DEPTH_RESERVED),
		targetDepthNow: 0,
		clip: NO_CLIP,
		clipRecorded: false,
		renderTargetScale: 0.0,
		masks: [],
		maskTotal: 0,
		paintStarts: [],
		paintEnds: [],
		paintStates: [],
		paintSerials: [],
		paintEnd: NO_PAINT,
		painted: false,
		paintedW: 0.0,
		paintedH: 0.0,
		paintedDpi: 0.0,
		paintedSmooth: false,
		paintedGeneration: 0,
		paintedTextures: 0,
		paintedFonts: 0,
		targetsPending: false,
		uploadAll: false,
		dirtyVertices: false,
		dirtySprites: false,
		dirtyUi: new Array(2),
		dirtyUiTotal: 0,
		uiSkipped: 0,
		uiCopied: 0,
		resetSerial: 0,
		segmented: false,
		segmentStart: 0,
		limited: false,
		limit: NO_PAINT,
		spill: NO_PAINT,
		writesRefused: false,
		scopes: [],
		scopeTotal: 0,
		scopeNow: NO_SCOPE,
		cameraScope: NO_SCOPE,
		scopeValues: new Array(SCOPE_FLOATS),
		targetScopeSaves: new Array(TARGET_DEPTH_RESERVED),
		originX: 0.0,
		originY: 0.0,
		runStart: 0,
		runOpen: false,
		curPipeline: Pipeline.Vertex,
		runReason: BreakReason.First,
		curView: 0,
		curBlend: BlendMode.Alpha,
		curSampler: 0,
		sceneSmooth: true,
		curEffect: NO_EFFECT,
		curShader: NO_SHADER,
		curBlock: 0,
		curHomography: identityHomography(),
		frameLive: true,
		fbW: 0.0,
		fbH: 0.0,
		frameDpi: 1.0,
		targetsFlushed: false,
		prepared: false,
		preparedFrame: 0,
		screenCursor: 0,
		openingInstances: 0,
		openingPass: 0,
		savedView: new Array(TARGET_DEPTH_RESERVED),
		savedRun: new Array(TARGET_DEPTH_RESERVED * SAVED_RUN_FLOATS),
		savedSize: new Array(TARGET_DEPTH_RESERVED * 4),
		curMat: NO_COLOR_MATRIX,
		curAdd: rgba(0.0, 0.0, 0.0, 0.0),
		curKey: rgba(0.0, 0.0, 0.0, 0.0),
		clipStack: new Array(16),
		maskIndices: new Array(16),
		clipDepth: 0,
		laneRunWasOpen: false,
		scopeDepths: [],
		saved: [],
		savedUi: [],
		sharedEffects: [],
		sharedBlocks: [],
		watchedRow: NO_WATCHED_ROW,
		watchedFloats: [],
		effectBase: 0,
		laneOrder: [],
		laneSourceOffsets: [],
		laneSourceCounts: [],
		laneOutputs: [],
		laneOffsets: [],
		laneOut: [],
		laneScratch: [],
		laneScratchUi: [],
		laneBySprite: [],
		laneByUi: [],
		laneByVertex: [],
	};
}

export function useContext(next: DrawContext2D): void { activeContext = next; }
export function isDefaultContext(context: DrawContext2D): boolean {
	return context === defaultContext;
}
export function useDefaultContext(): void { activeContext = defaultContext; }
export function currentContext(): DrawContext2D { return activeContext; }

export function retireContext(id: int32): void {
	serials[id] = serials[id] + 1;
	freeContextIds.push(id);
	if (activeContext.id == id) { useDefaultContext(); }
}

export function resetContext(): void {
	activeContext.commandTotal = 0;
	activeContext.targetCommandTotal = 0;
	activeContext.effectTotal = 0;
	activeContext.blockTotal = 0;
	activeContext.pointTotal = 0;
	activeContext.vertexTotal = 0;
	activeContext.uiInstanceTotal = 0;
	activeContext.spriteInstanceTotal = 0;
	activeContext.clipRecorded = false;
	// The rect too, not only the flag. Leaving it meant the first command of a new frame
	// carried the last clip of the previous one; `popClip` records (0,0,0,0) at depth zero so
	// a balanced frame always ended clear and production never noticed, but an unbalanced one
	// would have scissored to a stale rect - and T1 found it at once, because a snapshot then
	// depended on which test had run before it in the same process.
	activeContext.clip = NO_CLIP;
	activeContext.renderTargetScale = 0.0;
	activeContext.targetDepthNow = 0;
	activeContext.maskTotal = 0;
	activeContext.targetsPending = true;
	activeContext.uploadAll = true;
	activeContext.limited = false;
	activeContext.scopeTotal = 0;
	activeContext.scopeNow = NO_SCOPE;
	activeContext.cameraScope = NO_SCOPE;
	activeContext.dirtyVertices = false;
	activeContext.dirtySprites = false;
	activeContext.dirtyUiTotal = 0;
	serials[activeContext.id] = serials[activeContext.id] + 1;
	activeContext.resetSerial = serials[activeContext.id];
}

export function contextSerial(id: int32): int32 { return serials[id]; }

export function pushScope(record: ScopeRecord): int32 {
	const at: int32 = activeContext.scopeTotal;
	if (at < (activeContext.scopes.length as int32)) {
		activeContext.scopes[at] = record;
	} else {
		activeContext.scopes.push(record);
	}
	activeContext.scopeTotal = at + 1;
	return at;
}

export function resolveScopes(): void {
	const floats: int32 = activeContext.scopeTotal * SCOPE_FLOATS;
	while ((activeContext.scopeValues.length as int32) < floats) {
		activeContext.scopeValues.push(0.0);
	}
	for (let k: int32 = 0; k < activeContext.scopeTotal; k++) {
		const r: ScopeRecord = activeContext.scopes[k];
		const base: int32 = k * SCOPE_FLOATS;
		let x: float32 = r.x;
		let y: float32 = r.y;
		let right: float32 = r.x + r.w;
		let bottom: float32 = r.y + r.h;
		let sx: float32 = r.dx;
		let sy: float32 = r.dy;
		if (r.parent != NO_SCOPE) {
			const up: int32 = r.parent * SCOPE_FLOATS;
			const px: float32 = activeContext.scopeValues[up];
			const py: float32 = activeContext.scopeValues[up + 1];
			x = x + px;
			y = y + py;
			right = right + px;
			bottom = bottom + py;
			const vx: float32 = activeContext.scopeValues[up + 2];
			const vy: float32 = activeContext.scopeValues[up + 3];
			if (vx > x) { x = vx; }
			if (vy > y) { y = vy; }
			if (vx + activeContext.scopeValues[up + 4] < right) {
				right = vx + activeContext.scopeValues[up + 4];
			}
			if (vy + activeContext.scopeValues[up + 5] < bottom) {
				bottom = vy + activeContext.scopeValues[up + 5];
			}
			sx = sx + px;
			sy = sy + py;
		}
		activeContext.scopeValues[base] = sx;
		activeContext.scopeValues[base + 1] = sy;
		activeContext.scopeValues[base + 2] = x;
		activeContext.scopeValues[base + 3] = y;
		activeContext.scopeValues[base + 4] = right > x ? right - x : 0.0;
		activeContext.scopeValues[base + 5] = bottom > y ? bottom - y : 0.0;
	}
}

export function scopeRow(l: DrawContext2D, scope: int32): int32 {
	return scope == NO_SCOPE ? NO_SCOPE : l.scopes[scope].row;
}

export function pushMaskClip(c: MaskClip): int32 {
	const at: int32 = activeContext.maskTotal;
	if (at < (activeContext.masks.length as int32)) {
		activeContext.masks[at] = c;
	} else {
		activeContext.masks.push(c);
	}
	activeContext.maskTotal = at + 1;
	return at;
}

export function maskClipAt(index: int32): MaskClip { return activeContext.masks[index]; }

function growPaint(row: int32): void {
	while ((activeContext.paintStates.length as int32) <= row) {
		activeContext.paintStarts.push(NO_PAINT);
		activeContext.paintEnds.push(NO_PAINT);
		activeContext.paintStates.push(PaintState.Unpainted);
		activeContext.paintSerials.push(0);
	}
}

export function recordPaint(row: int32, start: PaintIndex, end: PaintIndex): void {
	growPaint(row);
	activeContext.paintStarts[row] = start;
	activeContext.paintEnds[row] = end;
	activeContext.paintStates[row] = PaintState.Painted;
	activeContext.paintSerials[row] = activeContext.resetSerial;
}

export function markPaintState(row: int32, state: PaintState): void {
	growPaint(row);
	activeContext.paintStates[row] = state;
	activeContext.paintSerials[row] = activeContext.resetSerial;
}

export function paintStateIn(l: DrawContext2D, row: int32): PaintState {
	if (row >= (l.paintStates.length as int32) || l.paintSerials[row] != l.resetSerial) {
		return PaintState.Unpainted;
	}
	return l.paintStates[row];
}

export function paintStateOf(row: int32): PaintState { return paintStateIn(activeContext, row); }

export function paintStartOf(row: int32): PaintIndex { return activeContext.paintStarts[row]; }

export function uploaded(): void {
	activeContext.uploadAll = false;
	activeContext.dirtyVertices = false;
	activeContext.dirtySprites = false;
	activeContext.dirtyUiTotal = 0;
}


export function saveRange(a: PaintIndex, b: PaintIndex): void {
	const ui: int32 = (b.uiInstances - a.uiInstances) * UI_WORDS;
	const sprites: int32 = (b.spriteInstances - a.spriteInstances) * REC_SPRITE_FLOATS;
	const points: int32 = (b.points - a.points) * VERTEX_FLOATS;
	const indices: int32 = b.vertices - a.vertices;
	growWords(activeContext.savedUi, ui + indices);
	growTo(activeContext.saved, sprites + points);
	if (ui > 0) {
		copyWords(activeContext.savedUi, 0, activeContext.uiInstances, a.uiInstances * UI_WORDS,
			ui);
	}
	if (sprites > 0) {
		copyFloats(activeContext.saved, 0, activeContext.spriteInstances,
			a.spriteInstances * REC_SPRITE_FLOATS, sprites);
	}
	if (points > 0) {
		copyFloats(activeContext.saved, sprites, activeContext.points, a.points * VERTEX_FLOATS,
			points);
	}
	if (indices > 0) {
		copyWords(activeContext.savedUi, ui, activeContext.indices, a.vertices, indices);
	}
}

function recordDiffers<T>(
	a: Readonly<Span<T>>, aAt: int32, b: Readonly<Span<T>>, bAt: int32, stride: int32,
): boolean {
	for (let f: int32 = 0; f < stride; f++) {
		if (a[aAt + f] != b[bAt + f]) { return true; }
	}
	return false;
}

function firstDiff<T>(
	a: Readonly<Span<T>>, aAt: int32, b: Readonly<Span<T>>, bAt: int32, records: int32,
	stride: int32,
): int32 | null {
	for (let r: int32 = 0; r < records; r++) {
		if (recordDiffers(a, aAt + r * stride, b, bAt + r * stride, stride)) { return r; }
	}
	return null;
}

function lastDiff<T>(
	a: Readonly<Span<T>>, aAt: int32, b: Readonly<Span<T>>, bAt: int32, records: int32,
	stride: int32,
): int32 {
	for (let r: int32 = records - 1; r >= 0; r--) {
		if (recordDiffers(a, aAt + r * stride, b, bAt + r * stride, stride)) { return r; }
	}
	console.log("void2d: lastDiff found no differing record after firstDiff found one");
	unreachable;
}

function addDirtyUi(from: int32, to: int32): void {
	const pairs: int32 = activeContext.dirtyUiTotal;
	if (pairs > 0 && activeContext.dirtyUi[pairs * 2 - 1] == from) {
		activeContext.dirtyUi[pairs * 2 - 1] = to;
		return;
	}
	while ((activeContext.dirtyUi.length as int32) < (pairs + 1) * 2) {
		activeContext.dirtyUi.push(0);
	}
	activeContext.dirtyUi[pairs * 2] = from;
	activeContext.dirtyUi[pairs * 2 + 1] = to;
	activeContext.dirtyUiTotal = pairs + 1;
}

const NOTE_WORD_INDEX_MAX: int64 = 2147483647;

export function beginSegments(a: PaintIndex): void {
	activeContext.segmented = true;
	activeContext.segmentStart = a.uiInstances;
}

export function endSegments(a: PaintIndex, b: PaintIndex): void {
	activeContext.segmented = false;
	const written: int32 = Math.min(activeContext.uiInstanceTotal, b.uiInstances);
	if (written > activeContext.segmentStart) {
		addDirtyUi(activeContext.segmentStart, written);
	}
	if (b.spriteInstances > a.spriteInstances) { activeContext.dirtySprites = true; }
	if (b.vertices > a.vertices) { activeContext.dirtyVertices = true; }
}

export function noteRange(a: PaintIndex, b: PaintIndex): void {
	if (b.uiInstances > a.uiInstances) {
		const uiEnd: int64 = (b.uiInstances as int64) * UI_WORDS;
		const savedUiEnd: int64 =
			((b.uiInstances as int64) - (a.uiInstances as int64)) * UI_WORDS;
		if (a.uiInstances < 0 || uiEnd > NOTE_WORD_INDEX_MAX ||
			savedUiEnd > NOTE_WORD_INDEX_MAX || uiEnd > activeContext.uiInstances.length ||
			savedUiEnd > activeContext.savedUi.length) {
			console.log("void2d: incomplete or unaddressable UI span in noteRange");
			unreachable;
		}
	}
	const ui: int32 = b.uiInstances - a.uiInstances;
	if (ui > 0) {
		const live: int32 = a.uiInstances * UI_WORDS;
		const first: int32 | null =
			firstDiff(activeContext.savedUi, 0, activeContext.uiInstances, live, ui, UI_WORDS);
		if (first !== null) {
			const last: int32 =
				lastDiff(activeContext.savedUi, 0, activeContext.uiInstances, live, ui, UI_WORDS);
			addDirtyUi(a.uiInstances + first, a.uiInstances + last + 1);
		}
	}
	const sprites: int32 = (b.spriteInstances - a.spriteInstances) * REC_SPRITE_FLOATS;
	if (sprites > 0 && firstDiff(activeContext.saved, 0, activeContext.spriteInstances,
		a.spriteInstances * REC_SPRITE_FLOATS, sprites, 1) !== null) {
		activeContext.dirtySprites = true;
	}
	const points: int32 = (b.points - a.points) * VERTEX_FLOATS;
	if (points > 0 && firstDiff(activeContext.saved, sprites, activeContext.points,
		a.points * VERTEX_FLOATS, points, 1) !== null) {
		activeContext.dirtyVertices = true;
	}
	const indices: int32 = b.vertices - a.vertices;
	if (indices > 0 && firstDiff(activeContext.savedUi, ui * UI_WORDS, activeContext.indices,
		a.vertices, indices, 1) !== null) {
		activeContext.dirtyVertices = true;
	}
}
export function paintEndOf(row: int32): PaintIndex { return activeContext.paintEnds[row]; }

// Which pipeline set and device scale every command recorded from here will ask the replay
// to use. A zero scale is the swapchain, whose scale belongs to the frame.
export function setRenderTargetMode(on: boolean): void {
	activeContext.renderTargetScale = on ? 1.0 : 0.0;
}
export function renderTargetScaleNow(): float32 { return activeContext.renderTargetScale; }

export function commandCount(): int32 { return activeContext.commandTotal; }
export function targetCommandCount(): int32 { return activeContext.targetCommandTotal; }
export function targetDepth(): int32 { return activeContext.targetDepthNow; }

export function targetCommandField(index: int32, field: int32): float32 {
	return activeContext.targetCommands[index * COMMAND_FLOATS + field];
}
export function effectCount(): int32 { return activeContext.effectTotal; }
export function shaderBlockCount(): int32 { return activeContext.blockTotal; }

export function shaderBlockField(row: int32, field: int32): float32 {
	return activeContext.blocks[row * SHADER_BLOCK_FLOATS + field];
}
// Vertices drawn, three a triangle; pointCount is how many different ones are stored for them.
export function vertexCount(): int32 { return activeContext.vertexTotal; }
export function pointCount(): int32 { return activeContext.pointTotal; }

export function commandField(index: int32, field: int32): float32 {
	return activeContext.commands[index * COMMAND_FLOATS + field];
}

export function commandView(index: int32): uint32 {
	return joinView(commandField(index, CMD_VIEW), commandField(index, CMD_VIEW_HIGH));
}

export function targetCommandView(index: int32): uint32 {
	return joinView(targetCommandField(index, CMD_VIEW), targetCommandField(index, CMD_VIEW_HIGH));
}

function joinView(low: float32, high: float32): uint32 {
	return ((high as uint32) << 16) | (low as uint32);
}

function writeView(base: int32, view: uint32): void {
	activeContext.commands[base + CMD_VIEW] = (view & 0xFFFF) as float32;
	activeContext.commands[base + CMD_VIEW_HIGH] = (view >> 16) as float32;
}

export function effectField(index: int32, field: int32): float32 {
	return activeContext.effects[index * EFFECT_FLOATS + field];
}

export function effectMatrix(index: int32): Mat4 {
	return readColorMatrix(activeContext.effects, index * EFFECT_FLOATS);
}

export function vertexField(index: int32, field: int32): float32 {
	return activeContext.points[(activeContext.indices[index] as int32) * VERTEX_FLOATS + field];
}

// Grown in place and never shrunk, so a frame that peaked once does not reallocate again.
let spliceSource: DrawContext2D | null = null;

export function setSpliceSource(old: DrawContext2D | null): void { spliceSource = old; }

export function currentSpliceSource(): DrawContext2D | null { return spliceSource; }

export function copyUiInstances(old: DrawContext2D, first: int32, count: int32): void {
	if (count <= 0) { return; }
	const to: int32 = activeContext.uiInstanceTotal * UI_WORDS;
	growWords(activeContext.uiInstances, to + count * UI_WORDS);
	copyWords(activeContext.uiInstances, to, old.uiInstances, first * UI_WORDS, count * UI_WORDS);
	activeContext.uiInstanceTotal = activeContext.uiInstanceTotal + count;
	activeContext.uiCopied = activeContext.uiCopied + count;
}

export function copyPainted(old: DrawContext2D, a: PaintIndex, b: PaintIndex): void {
	copyUiInstances(old, a.uiInstances, b.uiInstances - a.uiInstances);
	const sprites: int32 = b.spriteInstances - a.spriteInstances;
	if (sprites > 0) {
		const to: int32 = activeContext.spriteInstanceTotal * REC_SPRITE_FLOATS;
		const from: int32 = a.spriteInstances * REC_SPRITE_FLOATS;
		growTo(activeContext.spriteInstances, to + sprites * REC_SPRITE_FLOATS);
		copyFloats(activeContext.spriteInstances, to, old.spriteInstances, from,
			sprites * REC_SPRITE_FLOATS);
		activeContext.spriteInstanceTotal = activeContext.spriteInstanceTotal + sprites;
	}
	const vertices: int32 = b.vertices - a.vertices;
	if (vertices > 0) {
		const shift: int32 = activeContext.pointTotal - a.points;
		const points: int32 = b.points - a.points;
		const to: int32 = activeContext.pointTotal * VERTEX_FLOATS;
		growTo(activeContext.points, to + points * VERTEX_FLOATS);
		copyFloats(activeContext.points, to, old.points, a.points * VERTEX_FLOATS,
			points * VERTEX_FLOATS);
		activeContext.pointTotal = activeContext.pointTotal + points;
		const at: int32 = activeContext.vertexTotal;
		growWords(activeContext.indices, at + vertices);
		for (let k: int32 = 0; k < vertices; k++) {
			activeContext.indices[at + k] = ((old.indices[a.vertices + k] as int32) + shift) as uint32;
		}
		activeContext.vertexTotal = at + vertices;
	}
}

export function limitWrites(end: PaintIndex): void {
	activeContext.limited = true;
	activeContext.writesRefused = false;
	activeContext.limit = end;
	activeContext.spill = activeContext.paintEnd;
}

export function unlimitWrites(): void { activeContext.limited = false; }

export function writesLimited(): boolean { return activeContext.limited; }

export function refuseWrites(): void { activeContext.writesRefused = true; }

export function writesRefused(): boolean { return activeContext.writesRefused; }

export function uiWritesSpilled(): boolean {
	return activeContext.limited && activeContext.uiInstanceTotal > activeContext.limit.uiInstances;
}

export function skipUiInstances(count: int32): void {
	const to: int32 = activeContext.uiInstanceTotal + count;
	if (!activeContext.limited || to > activeContext.limit.uiInstances) {
		console.log("void2d: UI records skipped outside a node's own range");
		unreachable;
	}
	if (activeContext.segmented && activeContext.uiInstanceTotal > activeContext.segmentStart) {
		addDirtyUi(activeContext.segmentStart, activeContext.uiInstanceTotal);
	}
	activeContext.uiInstanceTotal = to;
	activeContext.uiSkipped = activeContext.uiSkipped + count;
	activeContext.segmentStart = to;
}

export function recolourUiInstance(index: int32, fill: Color): void {
	if (index < 0 || index >= activeContext.uiInstanceTotal) {
		console.log(`void2d: recolour of UI record ${index} outside the ${activeContext.uiInstanceTotal} written`);
		unreachable;
	}
	const at: int32 = index * UI_WORDS + WORD_UI_COLOR_FILL;
	const packed: uint32 = packColor(fill);
	if (activeContext.uiInstances[at] == packed) { return; }
	activeContext.uiInstances[at] = packed;
	addDirtyUi(index, index + 1);
}

function vertexSlot(): int32 {
	if (!activeContext.limited || activeContext.vertexTotal < activeContext.limit.vertices) {
		return activeContext.vertexTotal;
	}
	const at: int32 = activeContext.spill.vertices;
	activeContext.spill = { ...activeContext.spill, vertices: at + 1 };
	return at;
}

function pointSlot(): int32 {
	if (!activeContext.limited || activeContext.pointTotal < activeContext.limit.points) {
		return activeContext.pointTotal;
	}
	const at: int32 = activeContext.spill.points;
	activeContext.spill = { ...activeContext.spill, points: at + 1 };
	return at;
}

function uiSlot(): int32 {
	if (!activeContext.limited || activeContext.uiInstanceTotal < activeContext.limit.uiInstances) {
		return activeContext.uiInstanceTotal;
	}
	const at: int32 = activeContext.spill.uiInstances;
	activeContext.spill = { ...activeContext.spill, uiInstances: at + 1 };
	return at;
}

function spriteSlot(): int32 {
	if (!activeContext.limited ||
			activeContext.spriteInstanceTotal < activeContext.limit.spriteInstances) {
		return activeContext.spriteInstanceTotal;
	}
	const at: int32 = activeContext.spill.spriteInstances;
	activeContext.spill = { ...activeContext.spill, spriteInstances: at + 1 };
	return at;
}

function effectSlot(): int32 {
	if (!activeContext.limited || activeContext.effectTotal < activeContext.limit.effects) {
		return activeContext.effectTotal;
	}
	const at: int32 = activeContext.spill.effects;
	activeContext.spill = { ...activeContext.spill, effects: at + 1 };
	return at;
}

function blockSlot(): int32 {
	if (!activeContext.limited || activeContext.blockTotal < activeContext.limit.blocks) {
		return activeContext.blockTotal;
	}
	const at: int32 = activeContext.spill.blocks;
	activeContext.spill = { ...activeContext.spill, blocks: at + 1 };
	return at;
}

function commandSlot(): int32 {
	if (!activeContext.limited || activeContext.commandTotal < activeContext.limit.commands) {
		return activeContext.commandTotal;
	}
	const at: int32 = activeContext.spill.commands;
	activeContext.spill = { ...activeContext.spill, commands: at + 1 };
	return at;
}

function growTo(ref stream: Vec<float32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = length; }
}

function growWords(ref stream: Vec<uint32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = length; }
}

export const NO_INSTANCE_CLIP: float32 = 1.0e9;

// The scissor's rect as x0 y0 x1 y1, snapped outward to device pixels as scissorRectOf snaps it;
// a scope's shift is whole device pixels, so snapping before it lands on the same edges.
function clipLane(): Bounds2D {
	const c: Clip = activeContext.clip;
	if (c.w < 0.0 || c.h < 0.0) { return { xMin: 0.0, yMin: 0.0, xMax: 0.0, yMax: 0.0 }; }
	if (c.w <= 0.0 || c.h <= 0.0) {
		const far: float32 = NO_INSTANCE_CLIP;
		return { xMin: -far, yMin: -far, xMax: far, yMax: far };
	}
	const s: float32 = activeContext.renderTargetScale != 0.0
		? activeContext.renderTargetScale
		: activeContext.frameDpi;
	return {
		xMin: (scissorMin(c.x, s) as float32) / s, yMin: (scissorMin(c.y, s) as float32) / s,
		xMax: (scissorMax(c.x + c.w, s) as float32) / s, yMax: (scissorMax(c.y + c.h, s) as float32) / s,
	};
}

function packColor(c: Color): uint32 {
	return (packChannel(c.r) as uint32) |
		((packChannel(c.g) as uint32) << 8) |
		((packChannel(c.b) as uint32) << 16) |
		((packChannel(c.a) as uint32) << 24);
}

// Draw one more vertex: its record goes to `points`, and the answer names it for repeatVertex.
export function pushVertex(
	x: float32,
	y: float32,
	u: float32,
	v: float32,
	r: float32,
	g: float32,
	b: float32,
	a: float32,
): int32 {
	const point: int32 = pointSlot();
	const base: int32 = point * VERTEX_FLOATS;
	growTo(activeContext.points, base + VERTEX_FLOATS);
	const record: float32[8] = [x, y, u, v, r, g, b, a];
	copyFloats(activeContext.points, base, record, 0, VERTEX_FLOATS);
	activeContext.pointTotal = activeContext.pointTotal + 1;
	repeatVertex(point);
	return point;
}

export function repeatVertex(point: int32): void {
	const at: int32 = vertexSlot();
	growWords(activeContext.indices, at + 1);
	activeContext.indices[at] = point as uint32;
	activeContext.vertexTotal = activeContext.vertexTotal + 1;
}

// Append one UI instance as the words the GPU reads: float lanes by their bits and colours
// packed to UBYTE4N here, once, instead of on every upload.
export function pushUiInstance(inst: UiInstance, originX: float32, originY: float32): void {
	pushClippedUi(inst, originX, originY, clipLane());
}

// The instance cut to `part`, a rect in the same units as its origin.
export function pushUiInstancePart(
	inst: UiInstance, part: Bounds2D, originX: float32, originY: float32,
): void {
	pushClippedUi(inst, originX, originY, overlap(clipLane(), {
		xMin: part.xMin - originX, yMin: part.yMin - originY,
		xMax: part.xMax - originX, yMax: part.yMax - originY,
	}));
}

function pushClippedUi(
	inst: UiInstance, originX: float32, originY: float32, clip: Bounds2D,
): void {
	const [u0, u1, u2, u3] = inst.uvRadii;
	const [bl, bt, br, bb] = inst.borders;
	const [p1, p2, p3] = inst.params;
	const [q0, q1, q2, q3] = inst.params1;
	const a: Transform2D = inst.affine;
	pushUiWords([
		floatBits(a.a), floatBits(a.b), floatBits(a.c), floatBits(a.d),
		floatBits(inst.x - originX), floatBits(inst.y - originY), floatBits(inst.w), floatBits(inst.h),
		floatBits(u0), floatBits(u1), floatBits(u2), floatBits(u3),
		floatBits(bl), floatBits(bt), floatBits(br), floatBits(bb),
		floatBits((inst.mode as int32) as float32), floatBits(p1), floatBits(p2), floatBits(p3),
		floatBits(q0), floatBits(q1), floatBits(q2), floatBits(q3),
		floatBits(clip.xMin), floatBits(clip.yMin), floatBits(clip.xMax), floatBits(clip.yMax),
		packColor(inst.fill), packColor(inst.border), packColor(inst.extra),
	]);
}

export function pushGlyphInstance(
	mode: InstanceMode,
	flag: float32,
	image: float32,
	affine: Transform2D,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	u0: float32,
	v0: float32,
	u1: float32,
	v1: float32,
	fill: Color,
	originX: float32,
	originY: float32,
): void {
	const clip: Bounds2D = clipLane();
	pushUiWords([
		floatBits(affine.a), floatBits(affine.b), floatBits(affine.c), floatBits(affine.d),
		floatBits(x - originX), floatBits(y - originY), floatBits(w), floatBits(h),
		floatBits(u0), floatBits(v0), floatBits(u1), floatBits(v1),
		0, 0, 0, 0,
		floatBits((mode as int32) as float32), floatBits(flag), 0, 0,
		0, floatBits(image), 0, 0,
		floatBits(clip.xMin), floatBits(clip.yMin), floatBits(clip.xMax), floatBits(clip.yMax),
		packColor(fill), 0, 0,
	]);
}

// The words in instanceLayout.ms's order, WORD_UI_AFFINE to WORD_UI_COLOR_EXTRA.
function pushUiWords(record: uint32[31]): void {
	const base: int32 = uiSlot() * UI_WORDS;
	growWords(activeContext.uiInstances, base + UI_WORDS);
	copyWords(activeContext.uiInstances, base, record, 0, UI_WORDS);
	activeContext.uiInstanceTotal = activeContext.uiInstanceTotal + 1;
}

// The sprite stream is separate rather than a wide record with unused lanes: guardrail 8
// says a sprite-only scene must not pay for the UI pipeline, and paying 31 words to record
// 16 is exactly that. It is also what makes B5 assertable - a sprite-only frame has
// uiInstanceCount() == 0, which no mode count could prove.
export function pushSpriteInstance(
	a: float32, b: float32, c: float32, d: float32,
	tx: float32, ty: float32, w: float32, h: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	const at: int32 = spriteSlot();
	growTo(activeContext.spriteInstances, (at + 1) * REC_SPRITE_FLOATS);
	putSpriteInstance(at, a, b, c, d, tx, ty, w, h, u0, v0, u1, v1, color);
	activeContext.spriteInstanceTotal = activeContext.spriteInstanceTotal + 1;
}

export function putSpriteInstance(
	index: int32,
	a: float32, b: float32, c: float32, d: float32,
	tx: float32, ty: float32, w: float32, h: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	const record: float32[REC_SPRITE_FLOATS] = [
		a, b, c, d, tx, ty, w, h, u0, v0, u1, v1, color.r, color.g, color.b, color.a,
	];
	copyFloats(activeContext.spriteInstances, index * REC_SPRITE_FLOATS, record, 0, REC_SPRITE_FLOATS);
}

export function uiInstanceCount(): int32 { return activeContext.uiInstanceTotal; }
export function spriteInstanceCount(): int32 { return activeContext.spriteInstanceTotal; }

export function uiInstanceWord(index: int32, word: int32): uint32 {
	return activeContext.uiInstances[index * UI_WORDS + word];
}

export function uiInstanceField(index: int32, word: int32): float32 {
	if (word >= WORD_UI_COLOR_FILL) {
		console.log(`void2d: UI word ${word} is a packed colour, not a float lane`);
		unreachable;
	}
	return floatOfBits(uiInstanceWord(index, word));
}

export function uiInstanceChannel(index: int32, word: int32, channel: int32): int32 {
	return ((uiInstanceWord(index, word) >> ((channel * 8) as uint32)) & 0xFF) as int32;
}

export function spriteInstanceField(index: int32, field: int32): float32 {
	return activeContext.spriteInstances[index * REC_SPRITE_FLOATS + field];
}

// What the frame will upload for its instances, in GPU bytes.
export function instanceUploadBytes(): int32 {
	return activeContext.uiInstanceTotal * UI_STRIDE +
		activeContext.spriteInstanceTotal * SPRITE_STRIDE;
}

// How many instances carry each mode. The counter A4 asks for a negative control on: it
// moves when an emitter changes mode, and a sprite-only frame reads zero across the board.
export function uiModeCount(mode: int32): int32 {
	let n: int32 = 0;
	for (let i: int32 = 0; i < activeContext.uiInstanceTotal; i++) {
		if ((uiInstanceField(i, WORD_UI_PARAMS0 + UI_PARAM_MODE) as int32) == mode) { n = n + 1; }
	}
	return n;
}

function textureTail(count: int32): int32 {
	return SHADER_BLOCK_FLOATS - SHADER_TEXTURE_FLOATS * count;
}

// Texture i of a row holding `count`: view low 16 bits, view high 16 bits, sampler index, each
// exact in a float32 as CMD_VIEW and CMD_VIEW_HIGH are.
export function readAppTexture(
	blocks: Readonly<Span<float32>>, row: int32, count: int32, i: int32,
): AppTexture {
	const at: int32 = row * SHADER_BLOCK_FLOATS + textureTail(count) + i * SHADER_TEXTURE_FLOATS;
	return {
		view: ((blocks[at + 1] as uint32) << 16) | (blocks[at] as uint32),
		sampler: blocks[at + 2] as int32,
	};
}

export function writeAppTexture(
	ref blocks: Vec<float32>, row: int32, count: int32, i: int32, t: AppTexture,
): void {
	const at: int32 = row * SHADER_BLOCK_FLOATS + textureTail(count) + i * SHADER_TEXTURE_FLOATS;
	blocks[at] = (t.view & 0xFFFF) as float32;
	blocks[at + 1] = (t.view >> 16) as float32;
	blocks[at + 2] = t.sampler as float32;
}

export function shaderRowView(row: int32, count: int32, i: int32): uint32 {
	return readAppTexture(activeContext.blocks, row, count, i).view;
}

export function shaderRowSampler(row: int32, count: int32, i: int32): int32 {
	return readAppTexture(activeContext.blocks, row, count, i).sampler;
}

export function pushShaderBlock(
	block: Readonly<Span<float32>>, textures: Readonly<Span<AppTexture>>,
): int32 {
	const tail: int32 = textureTail(textures.length as int32);
	if ((textures.length as int32) > MAX_APP_TEXTURES || (block.length as int32) > tail) {
		console.log(`void2d: a shader block of ${block.length} floats with ${textures.length} ` +
			`textures, past the ${tail} a block row holds before its texture tail`);
		unreachable;
	}
	const row: int32 = blockSlot();
	const base: int32 = row * SHADER_BLOCK_FLOATS;
	growTo(activeContext.blocks, base + SHADER_BLOCK_FLOATS);
	openRow(activeContext.blocks, activeContext.sharedBlocks, row, activeContext.limit.blocks,
		SHADER_BLOCK_FLOATS);
	for (let i: int32 = 0; i < SHADER_BLOCK_FLOATS; i++) {
		activeContext.blocks[base + i] = i < (block.length as int32) ? block[i] : 0.0;
	}
	for (let t: int32 = 0; t < (textures.length as int32); t++) {
		writeAppTexture(activeContext.blocks, row, textures.length as int32, t, textures[t]);
	}
	settleRow(activeContext.blocks, SHADER_BLOCK_FLOATS);
	activeContext.blockTotal = activeContext.blockTotal + 1;
	return row;
}

// A draw that keeps the row an earlier draw pushed, because its value is equal
// (draw.ms setEffect, setShader), reads that row past the node that wrote it.
export function shareEffectRow(row: int32): void {
	shareRow(activeContext.sharedEffects, row);
}

export function shareBlockRow(row: int32): void {
	shareRow(activeContext.sharedBlocks, row);
}

function shareRow(ref shared: Vec<boolean>, row: int32): void {
	while ((shared.length as int32) <= row) { shared.push(false); }
	shared[row] = true;
}

// A recording starts a row unshared. A node repainted in place may rewrite a
// shared row only with the floats it held, because the later nodes that read
// it are not repainted; a new value refuses the patch and the frame records
// again (settleRow).
function openRow(
	rows: Readonly<Span<float32>>, ref shared: Vec<boolean>, row: int32,
	limit: int32, floats: int32,
): void {
	const marked: boolean = row < (shared.length as int32) && shared[row];
	if (!activeContext.limited) {
		if (marked) { shared[row] = false; }
		return;
	}
	if (!marked || row >= limit) { return; }
	growTo(activeContext.watchedFloats, floats);
	copyFloats(activeContext.watchedFloats, 0, rows, row * floats, floats);
	activeContext.watchedRow = row;
}

function settleRow(rows: Readonly<Span<float32>>, floats: int32): void {
	const row: int32 = activeContext.watchedRow;
	if (row == NO_WATCHED_ROW) { return; }
	activeContext.watchedRow = NO_WATCHED_ROW;
	if (recordDiffers(rows, row * floats, activeContext.watchedFloats, 0, floats)) {
		activeContext.writesRefused = true;
	}
}

function writeShader(base: int32): void {
	activeContext.commands[base + CMD_SHADER] = activeContext.curShader as float32;
	activeContext.commands[base + CMD_SHADER_BLOCK] = activeContext.curBlock as float32;
}

// The colour pipeline as a row of its own. Returns the index a command should carry.

export function pushEffect(matrix: Mat4, add: Color, key: Color): int32 {
	const row: int32 = writeEffect(matrix, add, key);
	settleRow(activeContext.effects, EFFECT_FLOATS);
	return row;
}

function writeEffect(matrix: Mat4, add: Color, key: Color): int32 {
	const row: int32 = effectSlot();
	const base: int32 = row * EFFECT_FLOATS;
	activeContext.effectBase = base;
	growTo(activeContext.effects, base + EFFECT_FLOATS);
	openRow(activeContext.effects, activeContext.sharedEffects, row, activeContext.limit.effects,
		EFFECT_FLOATS);
	for (let i: int32 = 0; i < EFFECT_FLOATS; i++) { activeContext.effects[base + i] = 0.0; }
	writeColorMatrix(matrix, activeContext.effects, base);
	activeContext.effects[base + 16] = add.r;
	activeContext.effects[base + 17] = add.g;
	activeContext.effects[base + 18] = add.b;
	activeContext.effects[base + 19] = add.a;
	activeContext.effects[base + 20] = key.r;
	activeContext.effects[base + 21] = key.g;
	activeContext.effects[base + 22] = key.b;
	activeContext.effects[base + 23] = key.a;
	activeContext.effectTotal = activeContext.effectTotal + 1;
	return row;
}

export function pushGradientEffect(
	matrix: Mat4,
	add: Color,
	key: Color,
	kind: int32,
	space: int32,
	dither: boolean,
	middle: float32,
	p0: float32,
	p1: float32,
	p2: float32,
	p3: float32,
	c0: Color,
	c1: Color,
	c2: Color,
	ramp: Readonly<Span<float32>>,
): int32 {
	const index: int32 = writeEffect(matrix, add, key);
	const base: int32 = activeContext.effectBase;
	activeContext.effects[base + EFFECT_GRADIENT_META] = kind as float32;
	activeContext.effects[base + EFFECT_GRADIENT_META + 1] = space as float32;
	activeContext.effects[base + EFFECT_GRADIENT_META + 2] = dither ? 1.0 : 0.0;
	activeContext.effects[base + EFFECT_GRADIENT_META + 3] = middle;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS] = p0;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS + 1] = p1;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS + 2] = p2;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS + 3] = p3;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0] = c0.r;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0 + 1] = c0.g;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0 + 2] = c0.b;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0 + 3] = c0.a;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1] = c1.r;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1 + 1] = c1.g;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1 + 2] = c1.b;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1 + 3] = c1.a;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2] = c2.r;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2 + 1] = c2.g;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2 + 2] = c2.b;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2 + 3] = c2.a;
	for (let i: int32 = 0; i < (ramp.length as int32); i++) {
		activeContext.effects[base + EFFECT_GRADIENT_STOPS + i] = ramp[i];
	}
	settleRow(activeContext.effects, EFFECT_FLOATS);
	return index;
}

function startCommand(kind: CommandKind, reason: BreakReason): int32 {
	return startCommandUnder(kind, reason, activeContext.clip);
}

// A rect clip with no rotated edges and no rounded corners, which each UI instance's clip
// lane carries whole.
export function instanceClipped(c: Clip): boolean {
	const r: RoundClip = c.round;
	return c.uMax <= c.uMin
		&& r.topLeft <= 0.0 && r.topRight <= 0.0 && r.bottomRight <= 0.0 && r.bottomLeft <= 0.0;
}

// A UI run's instances cut themselves to an instance-clipped rect, so its scissor stays open
// and rect Masks inside one run share a command.
function scissorClipFor(pipeline: Pipeline): Clip {
	const c: Clip = activeContext.clip;
	return pipeline == Pipeline.Ui && instanceClipped(c) ? NO_CLIP : c;
}

const commandStart: float32[] = new Array(COMMAND_FLOATS);

function startCommandUnder(kind: CommandKind, reason: BreakReason, clip: Clip): int32 {
	const base: int32 = commandSlot() * COMMAND_FLOATS;
	growTo(activeContext.commands, base + COMMAND_FLOATS);
	commandStart[CMD_KIND] = (kind as int32) as float32;
	commandStart[CMD_EFFECT] = NO_EFFECT as float32;
	commandStart[CMD_BREAK] = (reason as int32) as float32;
	commandStart[CMD_CLIP_X] = clip.x;
	commandStart[CMD_CLIP_Y] = clip.y;
	commandStart[CMD_CLIP_W] = clip.w;
	commandStart[CMD_CLIP_H] = clip.h;
	commandStart[CMD_CLIP_U_X] = clip.ux;
	commandStart[CMD_CLIP_U_Y] = clip.uy;
	commandStart[CMD_CLIP_U_MIN] = clip.uMin;
	commandStart[CMD_CLIP_U_MAX] = clip.uMax;
	commandStart[CMD_CLIP_V_X] = clip.vx;
	commandStart[CMD_CLIP_V_Y] = clip.vy;
	commandStart[CMD_CLIP_V_MIN] = clip.vMin;
	commandStart[CMD_CLIP_V_MAX] = clip.vMax;
	const round: RoundClip = clip.round;
	commandStart[CMD_CLIP_ROUND_U] = round.ux;
	commandStart[CMD_CLIP_ROUND_U + 1] = round.uy;
	commandStart[CMD_CLIP_ROUND_U + 2] = round.uOffset;
	commandStart[CMD_CLIP_ROUND_U + 3] = round.uHalf;
	commandStart[CMD_CLIP_ROUND_V] = round.vx;
	commandStart[CMD_CLIP_ROUND_V + 1] = round.vy;
	commandStart[CMD_CLIP_ROUND_V + 2] = round.vOffset;
	commandStart[CMD_CLIP_ROUND_V + 3] = round.vHalf;
	commandStart[CMD_CLIP_RADII] = round.topLeft;
	commandStart[CMD_CLIP_RADII + 1] = round.topRight;
	commandStart[CMD_CLIP_RADII + 2] = round.bottomRight;
	commandStart[CMD_CLIP_RADII + 3] = round.bottomLeft;
	commandStart[CMD_RT_MODE] = activeContext.renderTargetScale;
	commandStart[CMD_SCOPE] = activeContext.scopeNow as float32;
	copyFloats(activeContext.commands, base, commandStart, 0, COMMAND_FLOATS);
	activeContext.commandTotal = activeContext.commandTotal + 1;
	return base;
}

// smooth * 2 + tileWrap. One function, because a packing that is open-coded in the emitter
// and re-derived in a test is a packing with two definitions.
export function samplerIndex(smooth: boolean, tileWrap: boolean): int32 {
	return (smooth ? 2 : 0) + (tileWrap ? 1 : 0);
}

export function recordDraw(
	reason: BreakReason,
	vertexOffset: int32,
	count: int32,
	view: uint32,
	blend: BlendMode,
	sampler: int32,
	effectIndex: int32,
): void {
	recordProjectiveDraw(
		reason, vertexOffset, count, view, blend, sampler, effectIndex, identityHomography());
}

// A vertex run whose vertices are points of a plane `m` maps to the pass. An affine `m` must be
// applied to the vertices instead, because the command keeps only a projective one.
export function recordProjectiveDraw(
	reason: BreakReason,
	vertexOffset: int32,
	count: int32,
	view: uint32,
	blend: BlendMode,
	sampler: int32,
	effectIndex: int32,
	m: Homography2D,
): void {
	const base: int32 = startCommand(CommandKind.Draw, reason);
	if (m.g != 0.0 || m.h != 0.0) {
		const at: int32 = base + CMD_HOMOGRAPHY;
		activeContext.commands[at] = m.a;
		activeContext.commands[at + 1] = m.b;
		activeContext.commands[at + 2] = m.c;
		activeContext.commands[at + 3] = m.d;
		activeContext.commands[at + 4] = m.tx;
		activeContext.commands[at + 5] = m.ty;
		activeContext.commands[at + 6] = m.g;
		activeContext.commands[at + 7] = m.h;
		activeContext.commands[at + 8] = m.i;
	}
	activeContext.commands[base + CMD_VERTEX_OFFSET] = vertexOffset as float32;
	activeContext.commands[base + CMD_VERTEX_COUNT] = count as float32;
	writeView(base, view);
	activeContext.commands[base + CMD_BLEND] = (blend as int32) as float32;
	activeContext.commands[base + CMD_SAMPLER] = sampler as float32;
	activeContext.commands[base + CMD_EFFECT] = effectIndex as float32;
	writeShader(base);
	wantPipeline(Program2D.Vertex, base);
}

// A run of unified-UI instances. Same shape as a sprite run - an instance range and a zero
// vertex count - because a third pipeline needs no new machinery, only its own record
// function and its own branch in the replay. What differs is the stream the offset indexes
// and the program the replay binds, and CMD_PIPELINE is what says which.
export function recordUiDraw(
	reason: BreakReason,
	instanceOffset: int32,
	count: int32,
	view: uint32,
	blend: BlendMode,
	sampler: int32,
	effect: int32,
): void {
	const base: int32 = startCommandUnder(CommandKind.Draw, reason, scissorClipFor(Pipeline.Ui));
	activeContext.commands[base + CMD_PIPELINE] = (Pipeline.Ui as int32) as float32;
	activeContext.commands[base + CMD_INSTANCE_OFFSET] = instanceOffset as float32;
	activeContext.commands[base + CMD_INSTANCE_COUNT] = count as float32;
	activeContext.commands[base + CMD_VERTEX_COUNT] = 0.0;
	writeView(base, view);
	activeContext.commands[base + CMD_BLEND] = (blend as int32) as float32;
	activeContext.commands[base + CMD_SAMPLER] = sampler as float32;
	activeContext.commands[base + CMD_EFFECT] = effect as float32;
	writeShader(base);
	wantPipeline(Program2D.Ui, base);
}

// A run of instanced sprites. It carries an instance range and a vertex count of zero; the
// replay branches on CMD_PIPELINE before it looks at the vertex count, which is what stops
// a zero there from silently dropping the run.
export function recordSpriteDraw(
	reason: BreakReason,
	instanceOffset: int32,
	count: int32,
	view: uint32,
	blend: BlendMode,
	sampler: int32,
): void {
	const base: int32 = startCommand(CommandKind.Draw, reason);
	activeContext.commands[base + CMD_PIPELINE] = (Pipeline.Sprite as int32) as float32;
	activeContext.commands[base + CMD_INSTANCE_OFFSET] = instanceOffset as float32;
	activeContext.commands[base + CMD_INSTANCE_COUNT] = count as float32;
	activeContext.commands[base + CMD_VERTEX_COUNT] = 0.0;
	writeView(base, view);
	activeContext.commands[base + CMD_BLEND] = (blend as int32) as float32;
	activeContext.commands[base + CMD_SAMPLER] = sampler as float32;
	activeContext.commands[base + CMD_EFFECT] = NO_EFFECT as float32;
	writeShader(base);
	wantPipeline(Program2D.Sprite, base);
}

// Open a render-target pass. Everything recorded until the matching `endTargetList` belongs
// to it. h2d saves and clears the clip per target (`h2d/Object.hx:896-956`): a Mask outside
// the filter must not scissor the target, whose coordinates are its own.
export function beginTargetList(
	rt: uint32,
	w: float32,
	h: float32,
	scale: float32,
	clearR: float32,
	clearG: float32,
	clearB: float32,
	clearA: float32,
): void {
	if (activeContext.targetDepthNow == (activeContext.targetMarks.length as int32)) {
		activeContext.targetMarks.push(0);
		activeContext.targetScaleSaves.push(0.0 as float32);
		activeContext.targetScopeSaves.push(0);
		activeContext.targetClipSaves.push(NO_CLIP);
		activeContext.targetClipRecordedSaves.push(false);
	}
	activeContext.targetMarks[activeContext.targetDepthNow] = activeContext.commandTotal;
	activeContext.targetScaleSaves[activeContext.targetDepthNow] = activeContext.renderTargetScale;
	activeContext.targetScopeSaves[activeContext.targetDepthNow] = activeContext.scopeNow;
	activeContext.targetClipSaves[activeContext.targetDepthNow] = activeContext.clip;
	activeContext.targetClipRecordedSaves[activeContext.targetDepthNow] = activeContext.clipRecorded;
	activeContext.targetDepthNow = activeContext.targetDepthNow + 1;
	const base: int32 = startCommand(CommandKind.TargetBegin, BreakReason.Barrier);
	writeView(base, rt);
	activeContext.commands[base + CMD_ARG0] = w;
	activeContext.commands[base + CMD_ARG1] = h;
	activeContext.commands[base + CMD_CLEAR_R] = clearR;
	activeContext.commands[base + CMD_CLEAR_G] = clearG;
	activeContext.commands[base + CMD_CLEAR_B] = clearB;
	activeContext.commands[base + CMD_CLEAR_A] = clearA;
	// Inside a target the clip starts empty and the offscreen pipeline set applies.
	activeContext.clipRecorded = false;
	activeContext.clip = NO_CLIP;
	activeContext.renderTargetScale = scale;
	activeContext.scopeNow = NO_SCOPE;
}

// in LIFO order the block is the tail of `commands`, so this is a copy of a few records and
// a count, and an inner target has already moved ahead of its consumer.
export function endTargetList(): boolean {
	if (activeContext.targetDepthNow <= 0) { return false; }
	startCommand(CommandKind.TargetEnd, BreakReason.Barrier);
	activeContext.targetDepthNow = activeContext.targetDepthNow - 1;
	const mark: int32 = activeContext.targetMarks[activeContext.targetDepthNow];
	const from: int32 = mark * COMMAND_FLOATS;
	const upto: int32 = activeContext.commandTotal * COMMAND_FLOATS;
	let write: int32 = activeContext.targetCommandTotal * COMMAND_FLOATS;
	growTo(activeContext.targetCommands, write + (upto - from));
	for (let i: int32 = from; i < upto; i++) {
		activeContext.targetCommands[write] = activeContext.commands[i];
		write = write + 1;
	}
	activeContext.targetCommandTotal = activeContext.targetCommandTotal +
		(activeContext.commandTotal - mark);
	activeContext.commandTotal = mark;
	activeContext.clip = activeContext.targetClipSaves[activeContext.targetDepthNow];
	activeContext.clipRecorded = activeContext.targetClipRecordedSaves[activeContext.targetDepthNow];
	activeContext.renderTargetScale = activeContext.targetScaleSaves[activeContext.targetDepthNow];
	activeContext.scopeNow = activeContext.targetScopeSaves[activeContext.targetDepthNow];
	return true;
}

// The clip the replay should be under from here on. The rect is a coarse hardware scissor;
// the two projection intervals are the exact four edges of a rotated Mask, and the round
// shape the corners of a rounded one.
export function recordClip(next: Clip): void {
	if (activeContext.clipRecorded && next == activeContext.clip) { return; }
	activeContext.clip = next;
	restateClip();
}

// The scissor command for the run about to open, in the form that run's own draw will carry.
export function restateClip(): void {
	activeContext.clipRecorded = true;
	startCommandUnder(
		CommandKind.Scissor, BreakReason.Clip, scissorClipFor(activeContext.curPipeline),
	);
}

// Whether a pipeline change moves the scissor a recorded draw would leave behind.
export function scissorFormsDiffer(from: Pipeline, to: Pipeline): boolean {
	return scissorClipFor(from) != scissorClipFor(to);
}

export function recordBlur(view: uint32, dirX: float32, dirY: float32): void {
	const base: int32 = startCommand(CommandKind.Blur, BreakReason.Barrier);
	writeView(base, view);
	activeContext.commands[base + CMD_ARG0] = dirX;
	activeContext.commands[base + CMD_ARG1] = dirY;
	activeContext.commands[base + CMD_BLEND] = (BlendMode.None as int32) as float32;
	wantPipelineSlot(pipelineSlot(Program2D.Blur as int32, 1, BlendMode.None as int32));
}

const PLACE_FIELDS: int32[] = [
	CMD_CLIP_X, CMD_CLIP_Y, CMD_CLIP_W, CMD_CLIP_H, CMD_RT_MODE, CMD_CLIP_U_X, CMD_CLIP_U_Y,
	CMD_CLIP_U_MIN, CMD_CLIP_U_MAX, CMD_CLIP_V_X, CMD_CLIP_V_Y, CMD_CLIP_V_MIN, CMD_CLIP_V_MAX,
	CMD_SCOPE,
	CMD_CLIP_ROUND_U, CMD_CLIP_ROUND_U + 1, CMD_CLIP_ROUND_U + 2, CMD_CLIP_ROUND_U + 3,
	CMD_CLIP_ROUND_V, CMD_CLIP_ROUND_V + 1, CMD_CLIP_ROUND_V + 2, CMD_CLIP_ROUND_V + 3,
	CMD_CLIP_RADII, CMD_CLIP_RADII + 1, CMD_CLIP_RADII + 2, CMD_CLIP_RADII + 3,
];


function isDraw(cmds: Readonly<Span<float32>>, base: int32): boolean {
	return (cmds[base + CMD_KIND] as int32) == (CommandKind.Draw as int32);
}

export function pipelineAt(cmds: Readonly<Span<float32>>, base: int32): Pipeline {
	return (cmds[base + CMD_PIPELINE] as int32) as Pipeline;
}

function offsetField(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return pipelineAt(cmds, base) == Pipeline.Vertex ? CMD_VERTEX_OFFSET : CMD_INSTANCE_OFFSET;
}

function countField(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return pipelineAt(cmds, base) == Pipeline.Vertex ? CMD_VERTEX_COUNT : CMD_INSTANCE_COUNT;
}

export function runOffset(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return cmds[base + offsetField(cmds, base)] as int32;
}

export function runCount(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return cmds[base + countField(cmds, base)] as int32;
}

// Two draws can be one when nothing but why they started, which records they draw and which row
// holds equal shader parameters tells them apart, so a field added to the command counts.
function sameRun(
	a: Readonly<Span<float32>>, ab: int32, b: Readonly<Span<float32>>, bb: int32,
): boolean {
	return isDraw(a, ab) && isDraw(b, bb) &&
		fieldsMatch(a, ab, b, bb, CMD_VIEW, CMD_SHADER_BLOCK) &&
		fieldsMatch(a, ab, b, bb, CMD_SHADER_BLOCK + 1, CMD_INSTANCE_OFFSET) &&
		fieldsMatch(a, ab, b, bb, CMD_INSTANCE_COUNT + 1, COMMAND_FLOATS) &&
		sameBlockRow(a[ab + CMD_SHADER_BLOCK] as int32, b[bb + CMD_SHADER_BLOCK] as int32);
}

function fieldsMatch(
	a: Readonly<Span<float32>>, ab: int32, b: Readonly<Span<float32>>, bb: int32, from: int32,
	to: int32,
): boolean {
	return floatsMatch(a, ab + from, b, bb + from, to - from);
}

function sameBlockRow(a: int32, b: int32): boolean {
	return a == b || floatsMatch(activeContext.blocks, a * SHADER_BLOCK_FLOATS,
		activeContext.blocks, b * SHADER_BLOCK_FLOATS, SHADER_BLOCK_FLOATS);
}

function breakBetween(
	prev: Readonly<Span<float32>>, pb: int32, next: Readonly<Span<float32>>, nb: int32,
): float32 {
	if (prev[pb + CMD_PIPELINE] != next[nb + CMD_PIPELINE]) {
		return (BreakReason.Pipeline as int32) as float32;
	}
	if (prev[pb + CMD_VIEW] != next[nb + CMD_VIEW] ||
			prev[pb + CMD_VIEW_HIGH] != next[nb + CMD_VIEW_HIGH]) {
		return (BreakReason.View as int32) as float32;
	}
	if (prev[pb + CMD_BLEND] != next[nb + CMD_BLEND]) {
		return (BreakReason.Blend as int32) as float32;
	}
	if (prev[pb + CMD_SAMPLER] != next[nb + CMD_SAMPLER]) {
		return (BreakReason.Sampler as int32) as float32;
	}
	if (!fieldsMatch(prev, pb, next, nb, CMD_SHADER, CMD_SHADER_BLOCK) ||
			!sameBlockRow(prev[pb + CMD_SHADER_BLOCK] as int32, next[nb + CMD_SHADER_BLOCK] as int32)) {
		return (BreakReason.Shader as int32) as float32;
	}
	if (!fieldsMatch(prev, pb, next, nb, CMD_HOMOGRAPHY, COMMAND_FLOATS)) {
		return (BreakReason.Projection as int32) as float32;
	}
	return next[nb + CMD_BREAK];
}

// Two sprite runs in a row that differ only in their view and whose instances are adjacent draw
// as one spriteMulti draw, PixiJS's Batcher.break over runs instead of elements: every other
// field, clip and scope included, must match, so the joined draw keeps painter's order.
export function spriteRunsJoin(cmds: Readonly<Span<float32>>, a: int32, b: int32): boolean {
	if (!isDraw(cmds, a) || !isDraw(cmds, b) || pipelineAt(cmds, a) != Pipeline.Sprite ||
		pipelineAt(cmds, b) != Pipeline.Sprite) {
		return false;
	}
	const shader: int32 = cmds[a + CMD_SHADER] as int32;
	if (shader < (noJoinShaders.length as int32) && noJoinShaders[shader]) { return false; }
	if (cmds[a + CMD_INSTANCE_OFFSET] + cmds[a + CMD_INSTANCE_COUNT] != cmds[b + CMD_INSTANCE_OFFSET]) {
		return false;
	}
	return fieldsMatch(cmds, a, cmds, b, CMD_KIND, CMD_BREAK) &&
		fieldsMatch(cmds, a, cmds, b, CMD_BREAK + 1, CMD_VIEW) &&
		fieldsMatch(cmds, a, cmds, b, CMD_VIEW + 1, CMD_INSTANCE_OFFSET) &&
		fieldsMatch(cmds, a, cmds, b, CMD_INSTANCE_COUNT + 1, CMD_VIEW_HIGH) &&
		fieldsMatch(cmds, a, cmds, b, CMD_VIEW_HIGH + 1, COMMAND_FLOATS);
}

// Wants the spriteMulti pipeline of every joined pair, on its recorded target or on `target`
// when it is 0 or 1.
export function wantJoinedSprites(cmds: Readonly<Span<float32>>, count: int32, target: int32): void {
	for (let i: int32 = 1; i < count; i++) {
		const base: int32 = i * COMMAND_FLOATS;
		if (!isDraw(cmds, base) || pipelineAt(cmds, base) != Pipeline.Sprite) { continue; }
		const on: int32 = target >= 0 ? target : (cmds[base + CMD_RT_MODE] != 0.0 ? 1 : 0);
		const slot: int32 = commandPipelineSlot(Program2D.SpriteMulti as int32, cmds, base, on);
		const wanted: boolean = slot < (wantedPipelines.length as int32) && wantedPipelines[slot];
		if (wanted || !spriteRunsJoin(cmds, base - COMMAND_FLOATS, base)) { continue; }
		wantPipelineSlot(slot);
	}
}

function recordWidth(pipeline: Pipeline): int32 {
	return match (pipeline) {
		Pipeline.Sprite => REC_SPRITE_FLOATS,
		Pipeline.Ui => UI_WORDS,
		Pipeline.Vertex => 1,
	};
}

function streamTotal(pipeline: Pipeline): int32 {
	return match (pipeline) {
		Pipeline.Sprite => activeContext.spriteInstanceTotal,
		Pipeline.Ui => activeContext.uiInstanceTotal,
		Pipeline.Vertex => activeContext.vertexTotal,
	};
}

function sized(ref v: Vec<int32>, n: int32): void {
	while ((v.length as int32) < n) { v.push(0); }
}

export function lanesReorderable(c0: int32, c1: int32): boolean {
	if (c1 <= c0) { return false; }
	for (let c: int32 = c0; c < c1; c++) {
		const base: int32 = c * COMMAND_FLOATS;
		if (!isDraw(activeContext.commands, base)) { return false; }
		if ((activeContext.commands[base + CMD_EFFECT] as int32) != NO_EFFECT) { return false; }
		for (const f of PLACE_FIELDS) {
			if (activeContext.commands[base + f] != activeContext.commands[c0 * COMMAND_FLOATS + f]) {
				return false;
			}
		}
	}
	return true;
}

function orderLanes(c0: int32, c1: int32, marks: Readonly<Span<int32>>, reorder: boolean): void {
	while ((activeContext.laneOrder.length as int32) > 0) { activeContext.laneOrder.pop(); }
	if (!reorder) {
		for (let c: int32 = c0; c < c1; c++) { activeContext.laneOrder.push(c); }
		return;
	}
	const children: int32 = marks.length as int32;
	let lane: int32 = 0;
	let any: boolean = true;
	while (any) {
		any = false;
		for (let k: int32 = 0; k < children; k++) {
			const to: int32 = k + 1 < children ? marks[k + 1] : c1;
			if (marks[k] + lane < to) {
				activeContext.laneOrder.push(marks[k] + lane);
				any = true;
			}
		}
		lane = lane + 1;
	}
}

function permuteStream(pipeline: Pipeline, lo: int32, c0: int32): void {
	const width: int32 = recordWidth(pipeline);
	const total: int32 = streamTotal(pipeline);
	if (total <= lo) { return; }
	const span: int32 = (total - lo) * width;
	if (pipeline == Pipeline.Sprite) {
		growTo(activeContext.laneScratch, span);
	} else {
		growWords(activeContext.laneScratchUi, span);
	}
	let covered: int32 = 0;
	for (const src of activeContext.laneOrder) {
		if (pipelineAt(activeContext.commands, src * COMMAND_FLOATS) == pipeline) {
			covered = covered + activeContext.laneSourceCounts[src - c0];
		}
	}
	if (covered != total - lo) {
		console.log(
			`void2d: a lane region's ${pipeline.toString()} runs cover ${covered} of its ` +
			`${total - lo} records`,
		);
		unreachable;
	}
	match (pipeline) {
		Pipeline.Sprite => {
			copyFloats(activeContext.laneScratch, 0, activeContext.spriteInstances, lo * width, span);
		},
		Pipeline.Ui => {
			copyWords(activeContext.laneScratchUi, 0, activeContext.uiInstances, lo * width, span);
		},
		Pipeline.Vertex => {
			copyWords(activeContext.laneScratchUi, 0, activeContext.indices, lo * width, span);
		},
	}
	for (const src of activeContext.laneOrder) {
		if (pipelineAt(activeContext.commands, src * COMMAND_FLOATS) != pipeline) { continue; }
		const n: int32 = activeContext.laneSourceCounts[src - c0] * width;
		if (n == 0) { continue; }
		const from: int32 = (activeContext.laneSourceOffsets[src - c0] - lo) * width;
		const to: int32 = activeContext.laneOffsets[src - c0] * width;
		match (pipeline) {
			Pipeline.Sprite => {
				copyFloats(activeContext.spriteInstances, to, activeContext.laneScratch, from, n);
			},
			Pipeline.Ui => {
				copyWords(activeContext.uiInstances, to, activeContext.laneScratchUi, from, n);
			},
			Pipeline.Vertex => {
				copyWords(activeContext.indices, to, activeContext.laneScratchUi, from, n);
			},
		}
	}
}

export function layLanes(
	c0: int32,
	c1: int32,
	marks: Readonly<Span<int32>>,
	reorder: boolean,
	pred: int32,
	lo: PaintIndex,
): void {
	const sources: int32 = c1 - c0;
	sized(activeContext.laneSourceOffsets, sources);
	sized(activeContext.laneSourceCounts, sources);
	sized(activeContext.laneOutputs, sources);
	sized(activeContext.laneOffsets, sources);
	while ((activeContext.laneOut.length as int32) < sources * COMMAND_FLOATS) {
		activeContext.laneOut.push(0.0 as float32);
	}
	while ((activeContext.laneBySprite.length as int32) > 0) { activeContext.laneBySprite.pop(); }
	while ((activeContext.laneByUi.length as int32) > 0) { activeContext.laneByUi.pop(); }
	while ((activeContext.laneByVertex.length as int32) > 0) { activeContext.laneByVertex.pop(); }
	for (let c: int32 = c0; c < c1; c++) {
		const base: int32 = c * COMMAND_FLOATS;
		const drawn: boolean = isDraw(activeContext.commands, base);
		activeContext.laneSourceOffsets[c - c0] = drawn ? runOffset(activeContext.commands, base) : 0;
		activeContext.laneSourceCounts[c - c0] = drawn ? runCount(activeContext.commands, base) : 0;
		if (drawn) {
			match (pipelineAt(activeContext.commands, base)) {
				Pipeline.Sprite => { activeContext.laneBySprite.push(c); },
				Pipeline.Ui => { activeContext.laneByUi.push(c); },
				Pipeline.Vertex => { activeContext.laneByVertex.push(c); },
			}
		}
	}
	orderLanes(c0, c1, marks, reorder);
	let cursorSprite: int32 = lo.spriteInstances;
	let cursorUi: int32 = lo.uiInstances;
	let cursorVertex: int32 = lo.vertices;
	let outputs: int32 = 0;
	let previous: int32 = -1;
	for (const src of activeContext.laneOrder) {
		const sb: int32 = src * COMMAND_FLOATS;
		const count: int32 = activeContext.laneSourceCounts[src - c0];
		const pipeline: Pipeline = pipelineAt(activeContext.commands, sb);
		let at: int32 = activeContext.laneSourceOffsets[src - c0];
		if (reorder) {
			at = match (pipeline) {
				Pipeline.Sprite => cursorSprite,
				Pipeline.Ui => cursorUi,
				Pipeline.Vertex => cursorVertex,
			};
			match (pipeline) {
				Pipeline.Sprite => { cursorSprite = cursorSprite + count; },
				Pipeline.Ui => { cursorUi = cursorUi + count; },
				Pipeline.Vertex => { cursorVertex = cursorVertex + count; },
			}
		}
		activeContext.laneOffsets[src - c0] = at;
		const last: int32 = (outputs - 1) * COMMAND_FLOATS;
		if (outputs > 0 && sameRun(activeContext.laneOut, last, activeContext.commands, sb)
			&& runOffset(activeContext.laneOut, last) + runCount(activeContext.laneOut, last) == at) {
			activeContext.laneOut[last + countField(activeContext.laneOut, last)] =
				(runCount(activeContext.laneOut, last) + count) as float32;
			activeContext.laneOutputs[src - c0] = c0 + outputs - 1;
		} else {
			const ob: int32 = outputs * COMMAND_FLOATS;
			for (let f: int32 = 0; f < COMMAND_FLOATS; f++) {
				activeContext.laneOut[ob + f] = activeContext.commands[sb + f];
			}
			if (isDraw(activeContext.commands, sb)) {
				activeContext.laneOut[ob + offsetField(activeContext.laneOut, ob)] = at as float32;
			}
			if (outputs > 0 && previous != src - 1 && isDraw(activeContext.laneOut, last) &&
					isDraw(activeContext.laneOut, ob)) {
				activeContext.laneOut[ob + CMD_BREAK] =
					breakBetween(activeContext.laneOut, last, activeContext.laneOut, ob);
			}
			activeContext.laneOutputs[src - c0] = c0 + outputs;
			outputs = outputs + 1;
		}
		previous = src;
	}
	if (reorder) {
		permuteStream(Pipeline.Sprite, lo.spriteInstances, c0);
		permuteStream(Pipeline.Ui, lo.uiInstances, c0);
		permuteStream(Pipeline.Vertex, lo.vertices, c0);
	}
	let skip: int32 = 0;
	if (pred >= 0 && outputs > 0) {
		const pb: int32 = pred * COMMAND_FLOATS;
		if (sameRun(activeContext.commands, pb, activeContext.laneOut, 0)
			&& runOffset(activeContext.commands, pb) +
				runCount(activeContext.commands, pb) == runOffset(activeContext.laneOut, 0)) {
			activeContext.commands[pb + countField(activeContext.commands, pb)] =
				(runCount(activeContext.commands, pb) + runCount(activeContext.laneOut, 0)) as float32;
			skip = 1;
			for (let k: int32 = 0; k < sources; k++) {
				activeContext.laneOutputs[k] =
					activeContext.laneOutputs[k] == c0 ? pred : activeContext.laneOutputs[k] - 1;
			}
		}
	}
	for (let o: int32 = skip; o < outputs; o++) {
		for (let f: int32 = 0; f < COMMAND_FLOATS; f++) {
			activeContext.commands[(c0 + o - skip) * COMMAND_FLOATS + f] =
				activeContext.laneOut[o * COMMAND_FLOATS + f];
		}
	}
	activeContext.commandTotal = c0 + outputs - skip;
}

function holding(ids: Readonly<Span<int32>>, at: int32, count: int32, c0: int32): int32 {
	let low: int32 = 0;
	let high: int32 = (ids.length as int32) - 1;
	let found: int32 = -1;
	while (low <= high) {
		const middle: int32 = (low + high) / 2;
		if (activeContext.laneSourceOffsets[ids[middle] - c0] <= at) {
			found = middle;
			low = middle + 1;
		} else {
			high = middle - 1;
		}
	}
	if (found < 0) { return -1; }
	const src: int32 = ids[found];
	const end: int32 = activeContext.laneSourceOffsets[src - c0] +
		activeContext.laneSourceCounts[src - c0];
	return at + count <= end ? src : -1;
}

export function laneSourceHolding(pipeline: Pipeline, at: int32, count: int32, c0: int32): int32 {
	return match (pipeline) {
		Pipeline.Sprite => holding(activeContext.laneBySprite, at, count, c0),
		Pipeline.Ui => holding(activeContext.laneByUi, at, count, c0),
		Pipeline.Vertex => holding(activeContext.laneByVertex, at, count, c0),
	};
}

export function laneOutputOf(command: int32, c0: int32): int32 {
	return activeContext.laneOutputs[command - c0];
}
export function laneOffsetOf(command: int32, c0: int32): int32 {
	return activeContext.laneOffsets[command - c0];
}
export function laneSourceOffsetOf(command: int32, c0: int32): int32 {
	return activeContext.laneSourceOffsets[command - c0];
}

// How many Draw commands are in the stream — the draw-call count, known before a single
// sg_* call is made, which is what lets T4 gate it with no GPU.
export function drawCommandCount(): int32 {
	let count: int32 = 0;
	for (let i: int32 = 0; i < activeContext.commandTotal; i++) {
		if ((commandField(i, CMD_KIND) as int32) == (CommandKind.Draw as int32)) { count = count + 1; }
	}
	return count;
}

export function breakReasonName(reason: int32): string {
	return match (reason as BreakReason) {
		BreakReason.First => "first",
		BreakReason.View => "view",
		BreakReason.Blend => "blend",
		BreakReason.Sampler => "sampler",
		BreakReason.Effect => "effect",
		BreakReason.Clip => "clip",
		BreakReason.Barrier => "barrier",
		BreakReason.Pipeline => "pipeline",
		BreakReason.Shader => "shader",
		BreakReason.Projection => "projection",
	};
}

export function commandKindName(kind: int32): string {
	return match (kind as CommandKind) {
		CommandKind.Draw => "draw",
		CommandKind.Scissor => "scissor",
		CommandKind.Blur => "blur",
		CommandKind.TargetBegin => "target-begin",
		CommandKind.TargetEnd => "target-end",
	};
}

test "spriteRunsJoin's ranges skip exactly break, view, view high and the instance range" {
	assert CMD_KIND == 0 && CMD_KIND < CMD_BREAK && CMD_BREAK < CMD_VIEW;
	assert CMD_VIEW < CMD_INSTANCE_OFFSET && CMD_INSTANCE_COUNT == CMD_INSTANCE_OFFSET + 1;
	assert CMD_INSTANCE_COUNT < CMD_VIEW_HIGH && CMD_VIEW_HIGH < COMMAND_FLOATS;
}

test "a fresh activeContext is empty" {
	resetContext();
	assert commandCount() == 0;
	assert vertexCount() == 0;
	assert effectCount() == 0;
}

test "a view id past 2^24 reaches the replay whole, in the stream and in a target" {
	const view: uint32 = (291 << 16) | 5;
	const oneFloat: float32 = view as float32;
	assert view > 16777216;
	assert (oneFloat as uint32) != view;
	resetContext();
	recordDraw(BreakReason.View, 0, 6, view, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	recordBlur(view, 1.0, 0.0);
	assert commandView(0) == view;
	assert commandView(1) == view;
	assert commandViewOf(activeContext.commands[0..COMMAND_FLOATS]) == view;
	assert commandViewOf(activeContext.commands[COMMAND_FLOATS..COMMAND_FLOATS * 2]) == view;
	resetContext();
	beginTargetList(view, 64.0, 32.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(BreakReason.First, 0, 6, view, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	endTargetList();
	assert targetCommandView(0) == view;
	assert targetCommandView(1) == view;
}

test "a draw command carries its range and its reason" {
	resetContext();
	recordDraw(BreakReason.View, 12, 6, 3, BlendMode.Add, samplerIndex(false, true), NO_EFFECT);
	assert commandCount() == 1;
	assert (commandField(0, CMD_KIND) as int32) == (CommandKind.Draw as int32);
	assert (commandField(0, CMD_BREAK) as int32) == (BreakReason.View as int32);
	assert (commandField(0, CMD_VERTEX_OFFSET) as int32) == 12;
	assert (commandField(0, CMD_VERTEX_COUNT) as int32) == 6;
	assert commandView(0) == 3;
	assert (commandField(0, CMD_BLEND) as int32) == (BlendMode.Add as int32);
	assert (commandField(0, CMD_SAMPLER) as int32) == 1;
	assert (commandField(0, CMD_EFFECT) as int32) == NO_EFFECT;
}

test "the sampler index packs smooth and tileWrap into the four combinations" {
	assert samplerIndex(false, false) == 0;
	assert samplerIndex(false, true) == 1;
	assert samplerIndex(true, false) == 2;
	assert samplerIndex(true, true) == 3;
	// Every combination is a distinct slot, and there are exactly as many as batcher.c makes.
	assert samplerIndex(true, true) + 1 == SAMPLER_COUNT;
}

test "a closed target block leaves the swapchain activeContext for the target activeContext" {
	resetContext();
	recordDraw(BreakReason.First, 0, 6, 1, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	beginTargetList(7, 64.0, 32.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(BreakReason.First, 6, 6, 2, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	endTargetList();
	recordDraw(BreakReason.View, 12, 6, 3, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	assert commandCount() == 2;
	assert commandView(0) == 1;
	assert commandView(1) == 3;
	assert targetCommandCount() == 3;
	assert (targetCommandField(0, CMD_KIND) as int32) == (CommandKind.TargetBegin as int32);
	assert targetCommandView(0) == 7;
	assert targetCommandField(0, CMD_ARG0) == 64.0;
	assert targetCommandField(0, CMD_ARG1) == 32.0;
	assert targetCommandView(1) == 2;
	assert (targetCommandField(2, CMD_KIND) as int32) == (CommandKind.TargetEnd as int32);
	assert targetDepth() == 0;
}

test "a nested target is replayed before the target that consumes it" {
	resetContext();
	beginTargetList(10, 8.0, 8.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(BreakReason.First, 0, 6, 100, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	beginTargetList(11, 4.0, 4.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(BreakReason.First, 6, 6, 200, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	endTargetList();
	recordDraw(BreakReason.View, 12, 6, 300, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	endTargetList();
	assert commandCount() == 0;
	// inner: begin(11), draw 200, end — then outer: begin(10), draw 100, draw 300, end.
	assert (targetCommandField(0, CMD_KIND) as int32) == (CommandKind.TargetBegin as int32);
	assert targetCommandView(0) == 11;
	assert targetCommandView(1) == 200;
	assert (targetCommandField(2, CMD_KIND) as int32) == (CommandKind.TargetEnd as int32);
	assert (targetCommandField(3, CMD_KIND) as int32) == (CommandKind.TargetBegin as int32);
	assert targetCommandView(3) == 10;
	assert targetCommandView(4) == 100;
	assert targetCommandView(5) == 300;
	assert (targetCommandField(6, CMD_KIND) as int32) == (CommandKind.TargetEnd as int32);
	assert targetCommandCount() == 7;
}

test "a target starts with no clip and gives the outer clip back when it closes" {
	resetContext();
	recordClip({ ...NO_CLIP, x: 5.0, y: 6.0, w: 7.0, h: 8.0 });
	beginTargetList(3, 16.0, 16.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	// The outer Mask must not scissor the target: its coordinates are the target's own.
	recordClip({ ...NO_CLIP, x: 5.0, y: 6.0, w: 7.0, h: 8.0 });
	endTargetList();
	// And back outside, the outer clip is current again, so re-recording it is a no-op.
	recordClip({ ...NO_CLIP, x: 5.0, y: 6.0, w: 7.0, h: 8.0 });
	assert commandCount() == 1;
	assert targetCommandCount() == 3;
	assert (targetCommandField(1, CMD_KIND) as int32) == (CommandKind.Scissor as int32);
	assert (targetCommandField(1, CMD_EFFECT) as int32) == NO_EFFECT;
}

test "the target stack grows past the depth it reserved" {
	resetContext();
	for (let i: int32 = 0; i < 9; i++) {
		beginTargetList(1, 4.0, 4.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	}
	assert targetDepth() == 9;
	for (let i: int32 = 0; i < 9; i++) { assert endTargetList(); }
	assert targetDepth() == 0;
	assert !endTargetList();
}

test "recording the same clip twice records one scissor" {
	resetContext();
	recordClip({ ...NO_CLIP, w: 10.0, h: 10.0 });
	recordClip({ ...NO_CLIP, w: 10.0, h: 10.0 });
	assert commandCount() == 1;
	recordClip({ ...NO_CLIP, x: 1.0, w: 10.0, h: 10.0 });
	assert commandCount() == 2;
}

test "a draw inherits the clip that was recorded before it" {
	resetContext();
	recordClip({
		x: 4.0, y: 5.0, w: 6.0, h: 7.0,
		ux: 1.0, uy: 0.0, uMin: 4.0, uMax: 10.0,
		vx: 0.0, vy: 1.0, vMin: 5.0, vMax: 12.0,
		round: { ...NO_ROUND_CLIP, uHalf: 3.0, vHalf: 3.5, bottomLeft: 2.0 },
	});
	recordDraw(BreakReason.First, 0, 6, 1, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	assert commandField(1, CMD_CLIP_X) == 4.0;
	assert commandField(1, CMD_CLIP_Y) == 5.0;
	assert commandField(1, CMD_CLIP_W) == 6.0;
	assert commandField(1, CMD_CLIP_H) == 7.0;
	assert commandField(1, CMD_CLIP_U_X) == 1.0;
	assert commandField(1, CMD_CLIP_U_MIN) == 4.0;
	assert commandField(1, CMD_CLIP_V_Y) == 1.0;
	assert commandField(1, CMD_CLIP_V_MAX) == 12.0;
	assert commandField(1, CMD_CLIP_ROUND_U + 3) == 3.0;
	assert commandField(1, CMD_CLIP_ROUND_V + 3) == 3.5;
	assert commandField(1, CMD_CLIP_RADII + 3) == 2.0;
}

test "no color matrix records the identity" {
	resetContext();
	const none: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
	const index: int32 = pushEffect(NO_COLOR_MATRIX, none, none);
	assert index == 0;
	assert effectField(0, 0) == 1.0;
	assert effectField(0, 5) == 1.0;
	assert effectField(0, 10) == 1.0;
	assert effectField(0, 15) == 1.0;
	assert effectField(0, 1) == 0.0;
	assert effectField(0, 4) == 0.0;
}

// Exact binary fractions only: a float32 field compared against a float64 literal such as
// 0.4 fails on the last bit, and a harness test that fails for its own reasons is worse than
// no test.
test "vertices land where the offset says" {
	resetContext();
	pushVertex(1.0, 2.0, 0.25, 0.5, 0.125, 0.375, 0.625, 0.875);
	assert vertexCount() == 1;
	assert vertexField(0, 0) == 1.0;
	assert vertexField(0, 1) == 2.0;
	assert vertexField(0, 2) == 0.25;
	assert vertexField(0, 3) == 0.5;
	assert vertexField(0, 4) == 0.125;
	assert vertexField(0, 7) == 0.875;
}

test "a vertex drawn twice is stored once" {
	resetContext();
	pushVertex(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
	const point: int32 = pushVertex(3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
	repeatVertex(point);
	assert vertexCount() == 3 && pointCount() == 2;
	assert vertexField(1, 0) == 3.0 && vertexField(2, 0) == 3.0;
}

test "drawCommandCount counts draws and not scissors" {
	resetContext();
	recordClip({ ...NO_CLIP, w: 8.0, h: 8.0 });
	recordDraw(BreakReason.First, 0, 6, 1, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	recordDraw(BreakReason.View, 6, 6, 2, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	assert commandCount() == 3;
	assert drawCommandCount() == 2;
}

test "a command carries the pipeline set the replay must bind" {
	resetContext();
	recordDraw(BreakReason.First, 0, 6, 1, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	assert commandField(0, CMD_RT_MODE) == 0.0;
	setRenderTargetMode(true);
	recordDraw(BreakReason.Barrier, 6, 6, 1, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	assert commandField(1, CMD_RT_MODE) == 1.0;
	setRenderTargetMode(false);
}

test "every break reason and command kind has a name" {
	assert breakReasonName(BreakReason.View as int32).equals("view");
	assert breakReasonName(BreakReason.Sampler as int32).equals("sampler");
	assert breakReasonName(BreakReason.Barrier as int32).equals("barrier");
	assert commandKindName(CommandKind.Scissor as int32).equals("scissor");
	assert commandKindName(CommandKind.TargetBegin as int32).equals("target-begin");
}

test "every break reason an emitter can produce is one this module still defines" {
	// `BreakReason.Capacity` used to be here, produced by nothing and asserted only by a test
	// that named it - a value that could never appear in a stream, with a test that could
	// never fail. The recording side has no capacity limit at all: the streams are `Vec`s that
	// grow, and the only cap is on the GPU buffer, which is the replay's business and reports
	// itself by dropping the frame with an error.
	//
	// This is TESTING.md's "every command kind has a batch-break rule" cross-check in the one
	// direction that is assertable here: every reason still named is one `draw.ms` passes to
	// `recordDraw` or `startCommand`. If a reason is added and never emitted, the grep in that
	// file's review catches it; if one is emitted and not named, `commandKindName`'s match is
	// non-exhaustive and the compiler refuses to build.
	assert breakReasonName(BreakReason.First as int32).equals("first");
	assert breakReasonName(BreakReason.View as int32).equals("view");
	assert breakReasonName(BreakReason.Blend as int32).equals("blend");
	assert breakReasonName(BreakReason.Sampler as int32).equals("sampler");
	assert breakReasonName(BreakReason.Effect as int32).equals("effect");
	assert breakReasonName(BreakReason.Clip as int32).equals("clip");
	assert breakReasonName(BreakReason.Barrier as int32).equals("barrier");
	assert breakReasonName(BreakReason.Pipeline as int32).equals("pipeline");
}

const defaultContext: DrawContext2D = DrawContext2D.create();
let activeContext: DrawContext2D = defaultContext;
