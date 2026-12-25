import { TextStyle } from "../textStyle";
import { TextDirection } from "../textDirection";
import { roomy } from "../roomy";
import { faceMetrics, decorationMetrics } from "../face";
import { fontFace } from "../font";
import { resolveText } from "../bidiLayout";
import { constraintBox, mismatchedCells, mismatchedConstraints } from "./cellGrid";
import {
	LaidGlyph,
	LineBox,
	BidiRuns,
	LayoutBidi,
	TextLayout,
	ShapedText,
	clear,
	emptyBidiRuns,
} from "./layout";
import { LineOptions } from "./lineOptions";
import { LineShapes, WrittenLine } from "./lineShapes";
import {
	RowLimit,
	NO_ROW_LIMIT,
	holdsText,
	LineWrap,
	emptyWrap,
	rowInk,
	wrapHolds,
} from "./lineWrap";
import { wrapsAt, wrapParagraph, paragraphEndFrom } from "./paragraph";
import { rowHeight, alignShare, alignLines } from "./rowMetrics";
import { NO_RUN } from "./runs";
import { CachedShape, sharedWrap, keepWrap } from "./shapeStore";

let lineWritings: float64 = 0.0;

function lineValues(shaped: Readonly<ShapedText>): Vec<int32> {
	let out: Vec<int32> = new Array(0);
	let last: int32 = -1;
	for (const g of shaped.glyphs) {
		if (g.charIndex != last) { out.push(g.codepoint); }
		last = g.charIndex;
	}
	return out;
}

function wrapLine(
	shaped: ShapedText,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
	direction: TextDirection,
	primary: int32,
	rows: LineWrap,
): void {
	let held: BidiRuns = emptyBidiRuns();
	if (bidi) {
		let resolved: BidiRuns = emptyBidiRuns();
		resolveText(
			lineValues(shaped), direction, resolved.levels, resolved.resets, resolved.paragraphs,
		);
		held = move shaped.bidi;
		shaped.bidi = move resolved;
	}
	rows.glyphs.length = 0;
	rows.bidi.clear();
	rows.rows.length = 0;
	rows.ink.length = 0;
	rows.width = 0.0;
	rows.top = 0.0;
	const wrapping: boolean = wrapsAt(shaped, style, options, cells);
	wrapParagraph(
		shaped, 0, paragraphEndFrom(shaped, 0), style, options, cells, constraints,
		constraintBox(primary, style, options, constraints), wrapping, limit, primary, rows,
	);
	if (bidi) { shaped.bidi = move held; }
	rows.key = {
		valid: true, maxWidth: style.maxWidth, lineSpacing: style.lineSpacing,
		lineHeight: style.lineHeight, options: options, limit: limit,
		cells: [...cells], constraints: [...constraints], bidi: bidi,
	};
	rowInk(rows);
}

@noinline function missedWrap(
	cached: CachedShape,
	shaped: ShapedText,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
	direction: TextDirection,
	primary: int32,
): LineWrap {
	const shared: LineWrap | null = sharedWrap(
		cached, style, options, limit, cells, constraints, bidi,
	);
	if (shared !== null) { return shared; }
	const fresh: LineWrap = emptyWrap();
	wrapLine(shaped, style, options, limit, cells, constraints, bidi, direction, primary, fresh);
	keepWrap(cached, fresh);
	return fresh;
}

function sameRunIndices(shapes: LineShapes, li: int32, from: int32): boolean {
	const start: int32 = shapes.runMapStarts[li];
	const end: int32 = li + 1 < (shapes.runMapStarts.length as int32)
		? shapes.runMapStarts[li + 1]
		: shapes.runMap.length as int32;
	if (from + end - start > (shapes.writtenRuns.length as int32)) { return false; }
	for (let k: int32 = start; k < end; k++) {
		if (shapes.runMap[k] != shapes.writtenRuns[from + k - start]) { return false; }
	}
	return true;
}

function textFrom(shapes: Readonly<LineShapes>, line: int32): boolean {
	for (let li = line; li < (shapes.lines.length as int32); li++) {
		if (holdsText(shapes.lines[li].shaped.glyphs, 0)) { return true; }
	}
	return false;
}

struct LineStart {
	glyphs: int32;
	rows: int32;
	chars: int32;
	units: int32;
	bytes: int32;
	shaped: int32;
	top: float32;
}

function advance(this ref at: LineStart, shaped: ShapedText, wrap: LineWrap): void {
	const last: int32 = (shaped.glyphs.length as int32) - 1;
	at.glyphs = at.glyphs + (wrap.glyphs.length as int32);
	at.rows = at.rows + (wrap.rows.length as int32);
	at.chars = at.chars + (last >= 0 ? shaped.glyphs[last].charIndex + 1 : 0);
	at.units = at.units + shaped.units;
	at.bytes = at.bytes + shaped.bytes;
	at.shaped = at.shaped + (shaped.glyphs.length as int32);
	at.top = at.top + wrap.top;
}

function isWritten(shapes: LineShapes, li: int32, wrap: LineWrap, at: LineStart): boolean {
	return li < (shapes.written.length as int32) &&
		shapes.written[li].wrap === wrap && shapes.written[li].glyphs == at.glyphs &&
		shapes.written[li].rows == at.rows && shapes.written[li].chars == at.chars &&
		shapes.written[li].units == at.units && shapes.written[li].bytes == at.bytes &&
		shapes.written[li].shaped == at.shaped && shapes.written[li].top == at.top &&
		sameRunIndices(shapes, li, shapes.written[li].runs);
}

function noteWriting(shapes: LineShapes, li: int32, wrap: LineWrap, at: LineStart): void {
	lineWritings = lineWritings + 1.0;
	const writing: WrittenLine = {
		wrap: wrap, stamp: lineWritings, glyphs: at.glyphs, rows: at.rows, chars: at.chars,
		units: at.units, bytes: at.bytes, shaped: at.shaped, top: at.top,
		runs: shapes.runMapStarts[li],
	};
	if (li < (shapes.written.length as int32)) {
		shapes.written[li] = writing;
	} else {
		shapes.written.push(writing);
	}
}

function writeLine(
	shapes: LineShapes, li: int32, wrap: LineWrap, at: LineStart, ref out: TextLayout,
): void {
	const { glyphs, rows, chars, units, bytes, shaped, top } = at;
	for (let k: int32 = 0; k < (wrap.glyphs.length as int32); k++) {
		const g: LaidGlyph = wrap.glyphs[k];
		out.glyphs[glyphs + k] = {
			...g,
			line: g.line + rows,
			charIndex: g.charIndex + chars,
			index: g.index + units,
			byteStart: g.byteStart + bytes,
			byteEnd: g.byteEnd + bytes,
			run: g.run == NO_RUN ? NO_RUN : shapes.runMap[shapes.runMapStarts[li] + g.run],
		};
	}
	for (let k: int32 = 0; k < (wrap.rows.length as int32); k++) {
		const r: LineBox = wrap.rows[k];
		out.lines[rows + k] = {
			...r,
			firstGlyph: r.firstGlyph + glyphs,
			top: r.top + top,
			baseline: r.baseline + top,
			charStart: r.charStart + shaped,
			charEnd: r.charEnd + shaped,
			indexStart: r.indexStart + units,
			indexEnd: r.indexEnd + units,
			byteStart: r.byteStart + bytes,
			byteEnd: r.byteEnd + bytes,
		};
	}
}

function placeLine(
	shapes: LineShapes, li: int32, wrap: LineWrap, at: LineStart, ref out: TextLayout,
): void {
	const glyphEnd: int32 = at.glyphs + (wrap.glyphs.length as int32);
	const rowEnd: int32 = at.rows + (wrap.rows.length as int32);
	if ((out.glyphs.length as int32) < glyphEnd) { out.glyphs.length = glyphEnd; }
	if ((out.lines.length as int32) < rowEnd) { out.lines.length = rowEnd; }
	if (isWritten(shapes, li, wrap, at)) {
		shapes.written[li].runs = shapes.runMapStarts[li];
		return;
	}
	noteWriting(shapes, li, wrap, at);
	writeLine(shapes, li, wrap, at, out);
}

function append(this ref bidi: LayoutBidi, line: LayoutBidi): void {
	for (const level of line.levels) { bidi.levels.push(level); }
	for (const reset of line.resets) { bidi.resets.push(reset); }
	for (const x of line.logicalX) { bidi.logicalX.push(x); }
	for (const level of line.lineLevels) { bidi.lineLevels.push(level); }
}

// GPUI's WrappedLineLayout (line_layout.rs:277), cached with its wrap width per line
// (line_layout.rs:457-719): each hard line wraps on its own and keeps its rows while its shape,
// width, options and cells hold.
export function wrapLines(
	ref shapes: LineShapes,
	style: TextStyle,
	options: LineOptions,
	cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>,
	ref out: TextLayout,
): void {
	const count: int32 = shapes.lines.length as int32;
	let total: int32 = 0;
	let glyphs: int32 = 0;
	let anyBidi: boolean = false;
	for (let li: int32 = 0; li < count; li++) {
		total = total + shapes.lines[li].shaped.bytes;
		glyphs = glyphs + (shapes.lines[li].shaped.glyphs.length as int32);
		if ((shapes.lines[li].shaped.bidi.paragraphs.length as int32) > 0) { anyBidi = true; }
	}
	const gridded: boolean = !mismatchedCells(total, cellWidths) &&
		(cellWidths.length as int32) > 0;
	const constrained: boolean = !mismatchedConstraints(total, constraintWidths) &&
		(constraintWidths.length as int32) > 0;
	const primary: int32 = fontFace(style.font);
	out.bidi.clear();
	out.width = 0.0;
	shapes.glyphStarts.length = 0;
	shapes.rowStarts.length = 0;
	const shifts: boolean = alignShare(style.align) != 0.0;
	if (shifts || shapes.writtenShifted) { shapes.written.length = 0; }
	shapes.writtenShifted = shifts;
	if ((out.glyphs.length as int32) < glyphs) { out.glyphs.length = roomy(glyphs); }
	let at: LineStart = {
		glyphs: 0, rows: 0, chars: 0, units: 0, bytes: 0, shaped: 0, top: 0.0,
	};
	for (let li: int32 = 0; li < count; li++) {
		if (options.maxLines > 0 && at.rows >= options.maxLines) { break; }
		const shaped: ShapedText = shapes.lines[li].shaped;
		const end: int32 = at.bytes + shaped.bytes;
		const cells: Readonly<Span<uint8>> =
			cellWidths[(gridded ? at.bytes : 0)..(gridded ? end : 0)];
		const constraints: Readonly<Span<uint8>> =
			constraintWidths[(constrained ? at.bytes : 0)..(constrained ? end : 0)];
		const bidi: boolean = anyBidi && (shaped.bidi.paragraphs.length as int32) == 0;
		const limit: RowLimit = options.maxLines <= 0 ? NO_ROW_LIMIT : {
			rows: options.maxLines - at.rows, textBelow: textFrom(shapes, li + 1),
		};
		const held: boolean = wrapHolds(
			shapes.lines[li].wrap.key, style, options, limit, cells, constraints, bidi,
		);
		if (!held) {
			shapes.lines[li].wrap = missedWrap(
				shapes.lines[li].cached, shaped, style, options, limit, cells, constraints, bidi,
				shapes.direction, primary,
			);
		}
		const wrap: LineWrap = shapes.lines[li].wrap;
		shapes.glyphStarts.push(at.glyphs);
		shapes.rowStarts.push(at.rows);
		placeLine(shapes, li, wrap, at, out);
		out.bidi.append(wrap.bidi);
		if (wrap.width > out.width) { out.width = wrap.width; }
		at.advance(shaped, wrap);
	}
	out.glyphs.length = at.glyphs;
	out.lines.length = at.rows;
	shapes.written.shrink(shapes.rowStarts.length as int32);
	shapes.writtenRuns.length = 0;
	for (const r of shapes.runMap) { shapes.writtenRuns.push(r); }
	alignLines(out.glyphs, out.lines, style, out.width);
	const metrics = faceMetrics(primary, style.size);
	out.ascent = metrics.ascent;
	out.descent = metrics.descent;
	out.lineHeight = rowHeight(style, metrics);
	out.height = at.top - style.lineSpacing;
	out.decoration = decorationMetrics(primary, style.size);
}
