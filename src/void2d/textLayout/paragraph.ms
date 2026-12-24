import { TextStyle } from "../textStyle";
import { faceMetrics, FaceMetrics } from "../face";
import { CellMetrics } from "../nerdFont";
import { lineBreaks } from "../lineBreak";
import { reorderRow } from "./bidiRows";
import { NEWLINE, unitsOfCodepoint } from "./codepoints";
import { LaidGlyph, ShapedText } from "./layout";
import { Truncate, LineOptions } from "./lineOptions";
import { RowLimit, LineWrap } from "./lineWrap";
import {
	LineBreak,
	breakAfter,
	fitsUnbroken,
	lineWidthOf,
	forceCells,
	pushLine,
} from "./rowGlyphs";
import { tallestFaces, rowHeight } from "./rowMetrics";
import { pushTruncated } from "./truncate";
import { stop } from "../stop";

export function wrapsAt(
	shaped: ShapedText, style: TextStyle, options: LineOptions, cellWidths: Readonly<Span<uint8>>,
): boolean {
	const flows: boolean = options.truncate == Truncate.None || options.maxLines > 0;
	const wrapping: boolean = style.maxWidth > 0.0 && flows &&
		!fitsUnbroken(shaped, style.maxWidth, options.forceWidth, cellWidths);
	const count: int32 = shaped.glyphs.length as int32;
	if (wrapping && count > 0 && (shaped.breaks.length as int32) == 0) {
		shaped.breaks = lineBreaks(shaped.values);
		when (voidShaper) {
			for (let k = 0; k < count; k++) {
				if (!shaped.glyphs[k].shapeStart) { shaped.breaks[k] = false; }
			}
		}
	}
	return wrapping;
}

struct TextRange {
	indexStart: int32;
	indexEnd: int32;
	byteStart: int32;
	byteEnd: int32;
}

function rangeOf(shaped: ShapedText, start: int32, end: int32): TextRange {
	const atEnd: boolean = start >= (shaped.glyphs.length as int32);
	const indexStart: int32 = atEnd ? shaped.units : shaped.glyphs[start].index;
	const byteStart: int32 = atEnd ? shaped.bytes : shaped.glyphs[start].byteStart;
	return {
		indexStart: indexStart,
		indexEnd: end > start ? unitsTo(shaped, end) : indexStart,
		byteStart: byteStart,
		byteEnd: end > start ? shaped.glyphs[end - 1].byteEnd : byteStart,
	};
}

function pushRow(
	shaped: ShapedText,
	start: int32,
	end: int32,
	firstGlyph: int32,
	indent: float32,
	width: float32,
	style: TextStyle,
	primary: int32,
	onGrid: boolean,
	into: LineWrap,
): void {
	const glyphEnd: int32 = into.glyphs.length as int32;
	const fixed: boolean = style.lineHeight > 0.0;
	const box: FaceMetrics = fixed || onGrid
		? faceMetrics(primary, style.size)
		: tallestFaces(into.glyphs[firstGlyph..glyphEnd], shaped.boxes, primary, style);
	const height: float32 = rowHeight(style, box);
	const leading: float32 = fixed ? (height - box.ascent - box.descent) * 0.5 : 0.0;
	const range: TextRange = rangeOf(shaped, start, end);
	into.rows.push({
		firstGlyph: firstGlyph,
		glyphCount: glyphEnd - firstGlyph,
		x: indent,
		top: into.top,
		baseline: into.top + leading + box.ascent,
		height: height,
		width: width,
		charStart: start,
		charEnd: end,
		indexStart: range.indexStart,
		indexEnd: range.indexEnd,
		byteStart: range.byteStart,
		byteEnd: range.byteEnd,
	});
	if (indent + width > into.width) { into.width = indent + width; }
	into.top = into.top + height + style.lineSpacing;
}

export function wrapParagraph(
	shaped: ShapedText,
	start: int32,
	paragraphEnd: int32,
	style: TextStyle,
	options: LineOptions,
	cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>,
	cellBox: CellMetrics,
	wrapping: boolean,
	limit: RowLimit,
	primary: int32,
	into: LineWrap,
): void {
	const onGrid: boolean = options.forceWidth > 0.0;
	if (onGrid && (shaped.boxes.length as int32) > 0) {
		stop("a text box has its own width and cannot sit on a cell grid");
	}
	const elides: boolean = options.truncate != Truncate.None;
	let lineStart: int32 = start;
	let row: int32 = 0;
	while (true) {
		const indent: float32 = row > 0 ? options.hangingIndent : 0.0;
		row = row + 1;
		const last: boolean = row == limit.rows;
		const truncating: boolean = elides &&
			(last ? !onGrid : limit.rows == 0 && style.maxWidth > 0.0);
		const room: float32 = style.maxWidth > 0.0 ? style.maxWidth - indent : Infinity as float32;
		const lineBreak: LineBreak = wrapping && !truncating
			? breakAfter(shaped, lineStart, paragraphEnd, room, options, cellWidths)
			: { end: paragraphEnd, next: paragraphEnd };
		const end: int32 = lineBreak.end;
		const lineIndex: int32 = into.rows.length as int32;
		const firstGlyph: int32 = into.glyphs.length as int32;
		if (truncating) {
			pushTruncated(
				shaped, lineStart, end, lineIndex, into.glyphs, room,
				limit.textBelow ? Truncate.End : options.truncate, limit.textBelow,
			);
		} else {
			pushLine(shaped, lineStart, end, lineIndex, into.glyphs);
		}
		const width: float32 = onGrid
			? forceCells(
				into.glyphs, firstGlyph, options.forceWidth, cellWidths, constraintWidths, cellBox,
			)
			: lineWidthOf(into.glyphs, firstGlyph);
		reorderRow(shaped, lineStart, into.glyphs, firstGlyph, width, into.bidi);
		for (let k = firstGlyph; k < (into.glyphs.length as int32); k++) {
			into.glyphs[k].x = into.glyphs[k].x + indent;
		}
		pushRow(shaped, lineStart, end, firstGlyph, indent, width, style, primary, onGrid, into);
		if (last || lineBreak.next >= paragraphEnd) { break; }
		lineStart = lineBreak.next;
	}
}

export function paragraphEndFrom(shaped: ShapedText, start: int32): int32 {
	const count: int32 = shaped.glyphs.length as int32;
	let end: int32 = start;
	while (end < count && shaped.glyphs[end].codepoint != NEWLINE) { end = end + 1; }
	return end;
}

function unitsTo(shaped: ShapedText, end: int32): int32 {
	const last: LaidGlyph = shaped.glyphs[end - 1];
	return last.index + unitsOfCodepoint(last.codepoint);
}
