import { TextStyle } from "../textStyle";
import { TextDirection } from "../textDirection";
import { FontId, fontResolutionEpoch } from "../font";
import { ShapedText } from "./layout";
import { LineOptions } from "./lineOptions";
import { RowLimit, LineWrap, sameItems, wrapHolds } from "./lineWrap";
import { TextError } from "./refusal";
import { TextRun, RunShape } from "./runs";
import { shapeText } from "./shapeText";

struct WrapSlot {
	wrap: LineWrap;
	generation: int32;
}

export interface CachedShape {
	font: FontId;
	size: float32;
	letterSpacing: float32;
	direction: TextDirection;
	shaping: boolean;
	runLens: Vec<int32>;
	runShapes: Vec<RunShape>;
	breaks: Vec<int32>;
	shaped: ShapedText;
	wraps: Vec<WrapSlot>;
}

let shapesThisFrame: Map<string, CachedShape[]> = new Map<string, CachedShape[]>();
let shapesLastFrame: Map<string, CachedShape[]> = new Map<string, CachedShape[]>();

// GPUI's finish_frame (line_layout.rs:584-594): last frame's table is dropped, this frame's
// becomes the previous one.
let shapeFrame: int32 = -1;

let shapeEpoch: int32 = 0;
let shapeGeneration: int32 = 0;

export function advanceShapeFrame(frame: int32): void {
	if (frame == shapeFrame) { return; }
	shapeFrame = frame;
	shapeGeneration = shapeGeneration + 1;
	shapesLastFrame = shapesThisFrame;
	shapesThisFrame = new Map<string, CachedShape[]>();
}

export function clearShapeCache(): void {
	shapeGeneration = shapeGeneration + 2;
	shapesLastFrame = new Map<string, CachedShape[]>();
	shapesThisFrame = new Map<string, CachedShape[]>();
}

function syncShapeEpoch(): void {
	if (fontResolutionEpoch() != shapeEpoch) {
		clearShapeCache();
		shapeEpoch = fontResolutionEpoch();
	}
}

function findShape(
	table: Map<string, CachedShape[]>,
	lineText: string,
	style: TextStyle,
	runLens: Readonly<Span<int32>>,
	runShapes: Readonly<Span<RunShape>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
	shaping: boolean,
): CachedShape | null {
	const bucket = table.get(lineText);
	if (bucket === null) { return null; }
	for (const c of bucket) {
		if ((c.font as int32) == (style.font as int32) && c.size == style.size &&
			c.letterSpacing == style.letterSpacing && c.direction == direction &&
			c.shaping == shaping && sameItems(c.runLens, runLens) &&
			sameItems(c.runShapes, runShapes) && sameItems(c.breaks, breaks)) {
			return c;
		}
	}
	return null;
}

function keepShape(lineText: string, entry: CachedShape): void {
	const held = shapesThisFrame.get(lineText);
	let bucket: CachedShape[] = held === null ? new Array(0) : held;
	bucket.push(entry);
	shapesThisFrame.set(lineText, bucket);
}

@inline export function shapedLine(
	lineText: string,
	style: TextStyle,
	lineRuns: Readonly<Span<TextRun>>,
	runLens: Readonly<Span<int32>>,
	runShapes: Readonly<Span<RunShape>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
	shaping: boolean,
): Result<CachedShape, TextError> {
	syncShapeEpoch();
	const now = findShape(
		shapesThisFrame, lineText, style, runLens, runShapes, breaks, direction, shaping,
	);
	if (now !== null) { return Result.ok(now); }
	const before = findShape(
		shapesLastFrame, lineText, style, runLens, runShapes, breaks, direction, shaping,
	);
	if (before !== null) {
		keepShape(lineText, before);
		return Result.ok(before);
	}
	const shaped = shapeText(lineText, style, lineRuns, breaks, direction);
	if (!shaped.ok) { return Result.err(shaped.error); }
	const entry: CachedShape = {
		font: style.font, size: style.size, letterSpacing: style.letterSpacing,
		direction: direction, shaping: shaping, runLens: [...runLens],
		runShapes: [...runShapes], breaks: [...breaks], shaped: shaped.value, wraps: new Array(0),
	};
	keepShape(lineText, entry);
	return Result.ok(entry);
}

function liveWrap(slot: WrapSlot): boolean {
	return shapeGeneration - slot.generation <= 1;
}

// GPUI's layout_wrapped_line (line_layout.rs:597-650): a wrap is kept with its shape for the
// frame that made it and the next.
@inline export function sharedWrap(
	cached: CachedShape,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
): LineWrap | null {
	syncShapeEpoch();
	for (let k: int32 = 0; k < (cached.wraps.length as int32); k++) {
		const slot: WrapSlot = cached.wraps[k];
		if (liveWrap(slot) &&
			wrapHolds(slot.wrap.key, style, options, limit, cells, constraints, bidi)) {
			cached.wraps[k].generation = shapeGeneration;
			return slot.wrap;
		}
	}
	return null;
}

@inline export function keepWrap(cached: CachedShape, wrap: LineWrap): void {
	let live: int32 = 0;
	for (let k: int32 = 0; k < (cached.wraps.length as int32); k++) {
		if (liveWrap(cached.wraps[k])) {
			cached.wraps[live] = cached.wraps[k];
			live = live + 1;
		}
	}
	cached.wraps.shrink(live);
	cached.wraps.push({ wrap: wrap, generation: shapeGeneration });
}
