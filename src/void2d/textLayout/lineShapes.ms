import { TextStyle } from "../textStyle";
import { TextDirection } from "../textDirection";
import { fontResolutionEpoch } from "../font";
import { refuseBreaksOutside } from "./codepoints";
import { ShapedText } from "./layout";
import { LineWrap, UNWRAPPED } from "./lineWrap";
import { TextError } from "./refusal";
import { NO_RUN, TextRun, RunShape, runShapeAfter } from "./runs";
import { CachedShape, shapedLine } from "./shapeStore";
import { textShapingOn } from "./shaperCells";

export interface ShapedLine {
	text: string;
	runLens: Vec<int32>;
	runShapes: Vec<RunShape>;
	breaks: Vec<int32>;
	shaped: ShapedText;
	cached: CachedShape;
	wrap: LineWrap;
}

export interface LineShapes {
	style: TextStyle;
	shaping: boolean;
	direction: TextDirection;
	fontEpoch: int32;
	lines: Vec<ShapedLine>;
	runMap: Vec<int32>;
	runMapStarts: Vec<int32>;
	glyphStarts: Vec<int32>;
	rowStarts: Vec<int32>;
	written: Vec<WrittenLine>;
	writtenRuns: Vec<int32>;
	writtenShifted: boolean;
}

// Where wrapLines last wrote a line of the layout it fills. A line whose wrap, offsets and run
// indices are the same is already there; `stamp` names that writing, so placeLabel keeps the
// glyphs it placed from it. No two writings share a stamp.
export struct WrittenLine {
	wrap: LineWrap;
	stamp: float64;
	glyphs: int32;
	rows: int32;
	chars: int32;
	units: int32;
	bytes: int32;
	shaped: int32;
	top: float32;
	runs: int32;
}

export function emptyLineShapes(style: TextStyle): LineShapes {
	return {
		style: style, shaping: false, direction: TextDirection.Auto,
		fontEpoch: fontResolutionEpoch(), lines: new Array(0),
		runMap: new Array(0), runMapStarts: new Array(0),
		glyphStarts: new Array(0), rowStarts: new Array(0),
		written: new Array(0), writtenRuns: new Array(0), writtenShifted: false,
	};
}

function unitsOf(bytes: Readonly<Span<uint8>>, from: int32, to: int32): int32 {
	let units: int32 = 0;
	for (let i = from; i < to; i++) {
		const b: int32 = bytes[i] as int32;
		if ((b & 0xC0) != 0x80) { units = units + (b >= 0xF0 ? 2 : 1); }
	}
	return units;
}

function sameText(bytes: Readonly<Span<uint8>>, from: int32, to: int32, text: string): boolean {
	const other: Readonly<Span<uint8>> = text.asBytes();
	if ((other.length as int32) != to - from) { return false; }
	for (let k: int32 = from; k < to; k++) {
		if (bytes[k] != other[k - from]) { return false; }
	}
	return true;
}

struct HardLine {
	byteStart: int32;
	byteEnd: int32;
	unitStart: int32;
	unitEnd: int32;
}

struct KeptLines {
	count: int32;
	shift: int32;
	byText: Map<string, int32> | null;
}

function keptCount(
	cache: LineShapes, style: TextStyle, direction: TextDirection, shaping: boolean,
	fontEpoch: int32,
): int32 {
	const reusable: boolean = cache.fontEpoch == fontEpoch &&
		cache.shaping == shaping && cache.direction == direction &&
		cache.style.font == style.font && cache.style.size == style.size &&
		cache.style.letterSpacing == style.letterSpacing;
	return reusable ? cache.lines.length as int32 : 0;
}

function indexByText(lines: Readonly<Span<ShapedLine>>, count: int32): Map<string, int32> {
	let index: Map<string, int32> = new Map<string, int32>();
	for (let k: int32 = 0; k < count; k++) { index.set(lines[k].text, k); }
	return index;
}

function find(
	this ref kept: KeptLines, cache: LineShapes, text: string, line: HardLine, li: int32,
): ShapedLine | null {
	const near: int32 = li - kept.shift;
	if (near >= 0 && near < kept.count &&
		sameText(text.asBytes(), line.byteStart, line.byteEnd, cache.lines[near].text)) {
		return cache.lines[near];
	}
	if (kept.count == 0) { return null; }
	const byText: Map<string, int32> = kept.byText ?? indexByText(cache.lines, kept.count);
	kept.byText = byText;
	const found = byText.get(text.byteSlice(line.byteStart, line.byteEnd));
	if (found === null) { return null; }
	kept.shift = li - found;
	return cache.lines[found];
}

struct RunStart {
	run: int32;
	unitStart: int32;
}

function mapRuns(
	cache: LineShapes, runs: Readonly<Span<TextRun>>, line: HardLine, old: ShapedLine | null,
	ref at: RunStart,
): boolean {
	let alike: boolean = true;
	let pieces: int32 = 0;
	let previous: int32 = NO_RUN;
	while (at.run < (runs.length as int32) && at.unitStart < line.unitEnd) {
		const end: int32 = at.unitStart + runs[at.run].len;
		const len: int32 = Math.min(end, line.unitEnd) - Math.max(at.unitStart, line.unitStart);
		if (len > 0) {
			if (alike && old !== null) {
				alike = pieces < (old.runLens.length as int32) && old.runLens[pieces] == len &&
					old.runShapes[pieces] == runShapeAfter(runs, previous, at.run);
			}
			cache.runMap.push(at.run);
			pieces = pieces + 1;
			previous = at.run;
		}
		if (end > line.unitEnd) { break; }
		at.run = at.run + 1;
		at.unitStart = end;
	}
	return old !== null && alike && pieces == (old.runLens.length as int32);
}

function sameBreaks(
	old: ShapedLine, shapingBreaks: Readonly<Span<int32>>, line: HardLine,
): boolean {
	let seen: int32 = 0;
	for (const at of shapingBreaks) {
		if (at < line.unitStart || at >= line.unitEnd) { continue; }
		if (seen >= (old.breaks.length as int32) || old.breaks[seen] != at - line.unitStart) {
			return false;
		}
		seen = seen + 1;
	}
	return seen == (old.breaks.length as int32);
}

function shapeHardLine(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	cache: LineShapes,
	mapStart: int32,
	first: RunStart,
	shapingBreaks: Readonly<Span<int32>>,
	direction: TextDirection,
	shaping: boolean,
	line: HardLine,
): Result<ShapedLine, TextError> {
	let runLens: Vec<int32> = new Array(0);
	let runShapes: Vec<RunShape> = new Array(0);
	let lineRuns: Vec<TextRun> = new Array(0);
	let unit: int32 = first.unitStart;
	let walked: int32 = first.run;
	let previous: int32 = NO_RUN;
	for (let k: int32 = mapStart; k < (cache.runMap.length as int32); k++) {
		const r: int32 = cache.runMap[k];
		while (walked < r) {
			unit = unit + runs[walked].len;
			walked = walked + 1;
		}
		const end: int32 = Math.min(unit + runs[r].len, line.unitEnd);
		const len: int32 = end - Math.max(unit, line.unitStart);
		runLens.push(len);
		runShapes.push(runShapeAfter(runs, previous, r));
		previous = r;
		lineRuns.push({ ...runs[r], len: len });
	}
	let breaks: Vec<int32> = new Array(0);
	for (const b of shapingBreaks) {
		if (b >= line.unitStart && b < line.unitEnd) { breaks.push(b - line.unitStart); }
	}
	const whole: boolean = line.byteStart == 0 && line.byteEnd == (text.byteLength() as int32);
	const lineText: string = whole ? text : text.byteSlice(line.byteStart, line.byteEnd);
	const shaped = shapedLine(
		lineText, style, lineRuns, runLens, runShapes, breaks, direction, shaping,
	);
	if (!shaped.ok) {
		return Result.err({
			kind: shaped.error.kind, index: shaped.error.index + line.unitStart,
		});
	}
	return Result.ok({
		text: lineText, runLens: runLens, runShapes: runShapes, breaks: breaks,
		shaped: shaped.value.shaped, cached: shaped.value, wrap: UNWRAPPED,
	});
}

// GPUI's LineLayoutCache (line_layout.rs:457-719, shape_text text_system.rs:750): the text is
// shaped one hard line at a time and a line whose text, run slice, shaping breaks and style are
// unchanged keeps its shape, so an edit shapes only the lines it touched.
export function shapeLines(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	shapingBreaks: Readonly<Span<int32>>,
	direction: TextDirection,
	ref cache: LineShapes,
): Result<void, TextError> {
	const shaping: boolean = textShapingOn();
	const fontEpoch: int32 = fontResolutionEpoch();
	let kept: KeptLines = {
		count: keptCount(cache, style, direction, shaping, fontEpoch), shift: 0, byText: null,
	};
	const bytes: Readonly<Span<uint8>> = text.asBytes();
	const total: int32 = bytes.length as int32;
	refuseBreaksOutside(shapingBreaks, unitsOf(bytes, 0, total));
	let lines: Vec<ShapedLine> = new Array(0);
	cache.runMap.length = 0;
	cache.runMapStarts.length = 0;
	let start: int32 = 0;
	let unitStart: int32 = 0;
	let at: RunStart = { run: 0, unitStart: 0 };
	while (true) {
		const newline: int32 = text.byteIndexOf("\n", start);
		const stop: int32 = newline < 0 ? total : newline + 1;
		const line: HardLine = {
			byteStart: start, byteEnd: stop, unitStart: unitStart,
			unitEnd: unitStart + unitsOf(bytes, start, stop),
		};
		const old: ShapedLine | null = kept.find(cache, text, line, lines.length as int32);
		const mapStart: int32 = cache.runMap.length as int32;
		cache.runMapStarts.push(mapStart);
		const first: RunStart = at;
		const sameRuns: boolean = mapRuns(cache, runs, line, old, at);
		if (old !== null && sameRuns && sameBreaks(old, shapingBreaks, line)) {
			lines.push(old);
		} else {
			const shaped = try shapeHardLine(
				text, style, runs, cache, mapStart, first, shapingBreaks, direction, shaping, line,
			);
			lines.push(shaped);
		}
		if (newline < 0) { break; }
		start = stop;
		unitStart = line.unitEnd;
	}
	cache.style = style;
	cache.shaping = shaping;
	cache.direction = direction;
	cache.fontEpoch = fontEpoch;
	cache.lines = lines;
	return Result.ok(null);
}
