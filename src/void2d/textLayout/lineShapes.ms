import { TextStyle } from "../textStyle";
import { TextDirection } from "../textDirection";
import { fontResolutionEpoch } from "../font";
import { refuseBreaksOutside } from "./codepoints";
import { ShapedText } from "./layout";
import { LineWrap, UNWRAPPED } from "./lineWrap";
import { TextError } from "./refusal";
import { TextRun, RunShape } from "./runs";
import { CachedShape, shapedLine } from "./shapeStore";
import { textShapingOn } from "./shaperCells";

function runShape(this run: TextRun): RunShape {
	return { font: run.font, size: run.size, box: run.box };
}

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
		style: style, shaping: false, direction: TextDirection.Auto, fontEpoch: fontResolutionEpoch(),
		lines: new Array(0), runMap: new Array(0), runMapStarts: new Array(0), glyphStarts: new Array(0), rowStarts: new Array(0),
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
	const reusable: boolean = cache.fontEpoch == fontEpoch &&
		cache.shaping == shaping && cache.direction == direction &&
		cache.style.font == style.font && cache.style.size == style.size &&
		cache.style.letterSpacing == style.letterSpacing;
	const cached: int32 = reusable ? cache.lines.length as int32 : 0;
	let byText: Map<string, int32> | null = null;
	let shift: int32 = 0;
	const bytes: Readonly<Span<uint8>> = text.asBytes();
	const total: int32 = bytes.length as int32;
	refuseBreaksOutside(shapingBreaks, unitsOf(bytes, 0, total));
	let lines: Vec<ShapedLine> = new Array(0);
	cache.runMap.length = 0;
	cache.runMapStarts.length = 0;
	let start: int32 = 0;
	let unitStart: int32 = 0;
	let run: int32 = 0;
	let runStart: int32 = 0;
	while (true) {
		const newline: int32 = text.byteIndexOf("\n", start);
		const stop: int32 = newline < 0 ? total : newline + 1;
		const unitEnd: int32 = unitStart + unitsOf(bytes, start, stop);
		let hit: int32 = (lines.length as int32) - shift;
		if (hit < 0 || hit >= cached || !sameText(bytes, start, stop, cache.lines[hit].text)) {
			hit = -1;
			if (cached > 0) {
				if (byText === null) {
					let index: Map<string, int32> = new Map<string, int32>();
					for (let k: int32 = 0; k < cached; k++) { index.set(cache.lines[k].text, k); }
					byText = index;
				}
				const found = byText.get(text.byteSlice(start, stop));
				if (found !== null) {
					hit = found;
					shift = (lines.length as int32) - hit;
				}
			}
		}
		const mapStart: int32 = cache.runMap.length as int32;
		cache.runMapStarts.push(mapStart);
		const lineRun: int32 = run;
		const lineRunStart: int32 = runStart;
		let alike: boolean = hit >= 0;
		let pieces: int32 = 0;
		while (run < (runs.length as int32) && runStart < unitEnd) {
			const end: int32 = runStart + runs[run].len;
			const len: int32 = Math.min(end, unitEnd) - Math.max(runStart, unitStart);
			if (len > 0) {
				if (alike) {
					const old: ShapedLine = cache.lines[hit];
					alike = pieces < (old.runLens.length as int32) && old.runLens[pieces] == len &&
						old.runShapes[pieces] == runs[run].runShape();
				}
				cache.runMap.push(run);
				pieces = pieces + 1;
			}
			if (end > unitEnd) { break; }
			run = run + 1;
			runStart = end;
		}
		let breakCount: int32 = 0;
		for (const at of shapingBreaks) {
			if (at >= unitStart && at < unitEnd) {
				if (alike) {
					const old: ShapedLine = cache.lines[hit];
					alike = breakCount < (old.breaks.length as int32) &&
						old.breaks[breakCount] == at - unitStart;
				}
				breakCount = breakCount + 1;
			}
		}
		if (alike) {
			const old: ShapedLine = cache.lines[hit];
			alike = pieces == (old.runLens.length as int32) && breakCount == (old.breaks.length as int32);
		}
		if (alike) {
			lines.push(cache.lines[hit]);
		} else {
			let runLens: Vec<int32> = new Array(0);
			let runShapes: Vec<RunShape> = new Array(0);
			let lineRuns: Vec<TextRun> = new Array(0);
			let at: int32 = lineRunStart;
			let walked: int32 = lineRun;
			for (let k: int32 = mapStart; k < (cache.runMap.length as int32); k++) {
				const r: int32 = cache.runMap[k];
				while (walked < r) {
					at = at + runs[walked].len;
					walked = walked + 1;
				}
				const len: int32 = Math.min(at + runs[r].len, unitEnd) - Math.max(at, unitStart);
				runLens.push(len);
				runShapes.push(runs[r].runShape());
				lineRuns.push({ ...runs[r], len: len });
			}
			let breaks: Vec<int32> = new Array(0);
			for (const b of shapingBreaks) {
				if (b >= unitStart && b < unitEnd) { breaks.push(b - unitStart); }
			}
			const lineText: string = start == 0 && stop == total ? text : text.byteSlice(start, stop);
			const shaped = shapedLine(lineText, style, lineRuns, runLens, runShapes, breaks, direction, shaping);
			if (!shaped.ok) {
				return Result.err({ kind: shaped.error.kind, index: shaped.error.index + unitStart });
			}
			lines.push({
				text: lineText, runLens: runLens, runShapes: runShapes, breaks: breaks,
				shaped: shaped.value.shaped, cached: shaped.value, wrap: UNWRAPPED,
			});
		}
		if (newline < 0) { break; }
		start = stop;
		unitStart = unitEnd;
	}
	cache.style = style;
	cache.shaping = shaping;
	cache.direction = direction;
	cache.fontEpoch = fontEpoch;
	cache.lines = lines;
	return Result.ok(null);
}
