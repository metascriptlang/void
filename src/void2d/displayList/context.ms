import { Color, rgba } from "../types";
import { Homography2D, identityHomography } from "../homography";
import { Mat4 } from "../../math/math3d";
import { NO_COLOR_MATRIX } from "../effect";
import { BlendMode } from "../../gpu/state";
import { NO_SHADER, SCOPE_FLOATS, NO_SCOPE } from "../commandFields";
import { UI_WORDS, REC_SPRITE_FLOATS } from "../instanceLayout";
import { CoveringBox } from "../coverage";
import "../face";
import { BreakReason, Pipeline } from "./kinds";
import { EFFECT_FLOATS, SHADER_BLOCK_FLOATS, VERTEX_FLOATS, NO_EFFECT } from "./rowFields";
import {
	Clip, NO_CLIP, DrawCommand, MaskClip, PaintState, PaintIndex, ScopeRecord, NO_PAINT,
} from "./records";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

export const NO_WATCHED_ROW: int32 = -1;

const TARGET_DEPTH_RESERVED: int32 = 8;
export const SAVED_RUN_FLOATS: int32 = 5;

export interface DrawContext2D {
	id: int32;
	commands: Vec<DrawCommand>;
	effects: Vec<float32>;
	blocks: Vec<float32>;
	points: Vec<float32>;
	indices: Vec<uint32>;
	uiInstances: Vec<uint32>;
	spriteInstances: Vec<float32>;
	targetCommands: Vec<DrawCommand>;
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
	curView: ImageViewId;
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
	skipsHidden: boolean;
	covers: Vec<CoveringBox>;
	savedView: Vec<ImageViewId>;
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
	laneOut: Vec<DrawCommand>;
	laneScratch: Vec<float32>;
	laneScratchUi: Vec<uint32>;
	laneBySprite: Vec<int32>;
	laneByUi: Vec<int32>;
	laneByVertex: Vec<int32>;
}

let serials: Vec<int32> = [];
let freeContextIds: Vec<int32> = [];

let contextIssuedHook: ((id: int32) => void) | null = null;

const defaultContext: DrawContext2D = DrawContext2D.create();
export let activeContext: DrawContext2D = defaultContext;

export function setContextIssuedHook(hook: (id: int32) => void): void { contextIssuedHook = hook; }
export function contextCount(): int32 { return serials.length as int32; }

export function create(this typeof DrawContext2D): DrawContext2D {
	if ((freeContextIds.length as int32) > 0) { return DrawContext2D.twin(freeContextIds.pop()); }
	serials.push(0);
	const id: int32 = (serials.length as int32) - 1;
	if (contextIssuedHook != null) { contextIssuedHook(id); }
	return DrawContext2D.twin(id);
}

// Each starts with one record's worth of zeros so that `arr[0]` is always in bounds: a
// frame that records no effect at all would otherwise index an empty array to take its
// address. Counts come from the `*Total` variables, never from `.length`, so the seed is
// invisible to every reader.
export function twin(this typeof DrawContext2D, id: int32): DrawContext2D {
	return {
		id: id,
		commands: [],
		effects: new Array(EFFECT_FLOATS),
		blocks: new Array(SHADER_BLOCK_FLOATS),
		points: new Array(VERTEX_FLOATS),
		indices: [],
		uiInstances: new Array(UI_WORDS),
		spriteInstances: new Array(REC_SPRITE_FLOATS),
		targetCommands: [],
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
		curView: NO_VIEW,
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
		skipsHidden: false,
		covers: [],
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
