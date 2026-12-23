import { TextStyle } from "../textStyle";
import { TextDirection } from "../textDirection";
import { faceMetrics, decorationMetrics } from "../face";
import { fontFace } from "../font";
import { resolveText } from "../bidiLayout";
import { constraintBox, mismatchedCells, mismatchedConstraints } from "./cellGrid";
import { LaidGlyph, LineBox, BidiRuns, TextLayout, ShapedText } from "./layout";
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
	let held: BidiRuns = { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
	if (bidi) {
		let resolved: BidiRuns = { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
		resolveText(
			lineValues(shaped), direction, resolved.levels, resolved.resets, resolved.paragraphs,
		);
		held = move shaped.bidi;
		shaped.bidi = move resolved;
	}
	rows.glyphs.length = 0;
	rows.bidi.levels.length = 0;
	rows.bidi.resets.length = 0;
	rows.bidi.logicalX.length = 0;
	rows.bidi.lineLevels.length = 0;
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
	let kept: Vec<uint8> = new Array(0);
	for (const c of cells) { kept.push(c); }
	let keptConstraints: Vec<uint8> = new Array(0);
	for (const c of constraints) { keptConstraints.push(c); }
	rows.key = {
		valid: true, maxWidth: style.maxWidth, lineSpacing: style.lineSpacing,
		lineHeight: style.lineHeight, options: options, limit: limit,
		cells: kept, constraints: keptConstraints, bidi: bidi,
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
	const shared: LineWrap | null = sharedWrap(cached, style, options, limit, cells, constraints, bidi);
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
	let anyBidi: boolean = false;
	for (let li: int32 = 0; li < count; li++) {
		total = total + shapes.lines[li].shaped.bytes;
		if ((shapes.lines[li].shaped.bidi.paragraphs.length as int32) > 0) { anyBidi = true; }
	}
	const gridded: boolean = !mismatchedCells(total, cellWidths) &&
		(cellWidths.length as int32) > 0;
	const constrained: boolean = !mismatchedConstraints(total, constraintWidths) &&
		(constraintWidths.length as int32) > 0;
	const primary: int32 = fontFace(style.font);
	out.bidi.levels.length = 0;
	out.bidi.resets.length = 0;
	out.bidi.logicalX.length = 0;
	out.bidi.lineLevels.length = 0;
	out.width = 0.0;
	shapes.glyphStarts.length = 0;
	shapes.rowStarts.length = 0;
	const shifts: boolean = alignShare(style.align) != 0.0;
	if (shifts || shapes.writtenShifted) { shapes.written.length = 0; }
	shapes.writtenShifted = shifts;
	let top: float32 = 0.0;
	let chars: int32 = 0;
	let units: int32 = 0;
	let bytes: int32 = 0;
	let shapedBase: int32 = 0;
	let glyphBase: int32 = 0;
	let rowBase: int32 = 0;
	for (let li: int32 = 0; li < count; li++) {
		if (options.maxLines > 0 && rowBase >= options.maxLines) { break; }
		const shaped: ShapedText = shapes.lines[li].shaped;
		const cells: Readonly<Span<uint8>> =
			cellWidths[(gridded ? bytes : 0)..(gridded ? bytes + shaped.bytes : 0)];
		const constraints: Readonly<Span<uint8>> =
			constraintWidths[(constrained ? bytes : 0)..(constrained ? bytes + shaped.bytes : 0)];
		const bidi: boolean = anyBidi && (shaped.bidi.paragraphs.length as int32) == 0;
		const limit: RowLimit = options.maxLines <= 0 ? NO_ROW_LIMIT : {
			rows: options.maxLines - rowBase, textBelow: textFrom(shapes, li + 1),
		};
		if (!wrapHolds(shapes.lines[li].wrap.key, style, options, limit, cells, constraints, bidi)) {
			shapes.lines[li].wrap = missedWrap(
				shapes.lines[li].cached, shaped, style, options, limit, cells, constraints, bidi,
				shapes.direction, primary,
			);
		}
		const wrap: LineWrap = shapes.lines[li].wrap;
		shapes.glyphStarts.push(glyphBase);
		shapes.rowStarts.push(rowBase);
		const glyphEnd: int32 = glyphBase + (wrap.glyphs.length as int32);
		const rowEnd: int32 = rowBase + (wrap.rows.length as int32);
		if ((out.glyphs.length as int32) < glyphEnd) { out.glyphs.length = glyphEnd; }
		if ((out.lines.length as int32) < rowEnd) { out.lines.length = rowEnd; }
		const there: boolean = li < (shapes.written.length as int32) &&
			shapes.written[li].wrap === wrap && shapes.written[li].glyphs == glyphBase &&
			shapes.written[li].rows == rowBase && shapes.written[li].chars == chars &&
			shapes.written[li].units == units && shapes.written[li].bytes == bytes &&
			shapes.written[li].shaped == shapedBase && shapes.written[li].top == top &&
			sameRunIndices(shapes, li, shapes.written[li].runs);
		if (there) {
			shapes.written[li].runs = shapes.runMapStarts[li];
		} else {
			lineWritings = lineWritings + 1.0;
			const writing: WrittenLine = {
				wrap: wrap, stamp: lineWritings, glyphs: glyphBase, rows: rowBase, chars: chars,
				units: units, bytes: bytes, shaped: shapedBase, top: top, runs: shapes.runMapStarts[li],
			};
			if (li < (shapes.written.length as int32)) {
				shapes.written[li] = writing;
			} else {
				shapes.written.push(writing);
			}
			for (let k: int32 = 0; k < (wrap.glyphs.length as int32); k++) {
				const g: LaidGlyph = wrap.glyphs[k];
				out.glyphs[glyphBase + k] = {
					...g,
					line: g.line + rowBase,
					charIndex: g.charIndex + chars,
					index: g.index + units,
					byteStart: g.byteStart + bytes,
					byteEnd: g.byteEnd + bytes,
					run: g.run == NO_RUN ? NO_RUN : shapes.runMap[shapes.runMapStarts[li] + g.run],
				};
			}
			for (let k: int32 = 0; k < (wrap.rows.length as int32); k++) {
				const r: LineBox = wrap.rows[k];
				out.lines[rowBase + k] = {
					...r,
					firstGlyph: r.firstGlyph + glyphBase,
					top: r.top + top,
					baseline: r.baseline + top,
					charStart: r.charStart + shapedBase,
					charEnd: r.charEnd + shapedBase,
					indexStart: r.indexStart + units,
					indexEnd: r.indexEnd + units,
					byteStart: r.byteStart + bytes,
					byteEnd: r.byteEnd + bytes,
				};
			}
		}
		for (const level of wrap.bidi.levels) { out.bidi.levels.push(level); }
		for (const reset of wrap.bidi.resets) { out.bidi.resets.push(reset); }
		for (const x of wrap.bidi.logicalX) { out.bidi.logicalX.push(x); }
		for (const level of wrap.bidi.lineLevels) { out.bidi.lineLevels.push(level); }
		if (wrap.width > out.width) { out.width = wrap.width; }
		top = top + wrap.top;
		const last: int32 = (shaped.glyphs.length as int32) - 1;
		chars = chars + (last >= 0 ? shaped.glyphs[last].charIndex + 1 : 0);
		units = units + shaped.units;
		bytes = bytes + shaped.bytes;
		shapedBase = shapedBase + (shaped.glyphs.length as int32);
		glyphBase = glyphEnd;
		rowBase = rowEnd;
	}
	out.glyphs.length = glyphBase;
	out.lines.length = rowBase;
	shapes.written.shrink(shapes.rowStarts.length as int32);
	shapes.writtenRuns.length = 0;
	for (const r of shapes.runMap) { shapes.writtenRuns.push(r); }
	alignLines(out.glyphs, out.lines, style, out.width);
	const metrics = faceMetrics(primary, style.size);
	out.ascent = metrics.ascent;
	out.descent = metrics.descent;
	out.lineHeight = rowHeight(style, metrics);
	out.height = top - style.lineSpacing;
	out.decoration = decorationMetrics(primary, style.size);
}
