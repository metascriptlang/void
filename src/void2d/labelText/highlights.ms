import { LineBox, TextLayout, lineIsBidi, selectedExtents, xForIndex } from "../textLayout";
import { Color } from "../types";
import { HighlightSpan, LabelText, NO_CURSOR, TextHighlight } from "./records";
import { labelTexts } from "./table";

export function setLabelSelection(index: int32, start: int32, length: int32, color: Color): void {
	labelTexts[index].selection = { start: start, length: length, color: color };
	labelTexts[index].selectionStale = true;
}

export function setLabelHighlights(index: int32, highlights: Readonly<Span<TextHighlight>>): void {
	labelTexts[index].highlights = [...highlights];
	labelTexts[index].selectionStale = true;
}

// Whether the label draws a highlight or a selection.
export function highlighted(this entry: LabelText): boolean {
	return entry.selection.length > 0 || (entry.highlights.length as int32) > 0;
}

export function highlightColor(this entry: LabelText, highlight: int32): Color {
	return highlight < (entry.highlights.length as int32)
		? entry.highlights[highlight].color
		: entry.selection.color;
}

export const EMPTY_ROW_WIDTH: float32 = 4.0;
const SPAN_GAP: float32 = 2.0;

export function rowEnd(this layout: TextLayout, li: int32): float32 {
	const line: LineBox = layout.lines[li];
	if (line.glyphCount == 0) { return line.x; }
	let right: float32 = line.x;
	if (layout.lineIsBidi(li)) {
		for (let k = line.firstGlyph; k < line.firstGlyph + line.glyphCount; k++) {
			const edge: float32 = layout.glyphs[k].x + layout.glyphs[k].advance;
			if (edge > right) { right = edge; }
		}
		return right;
	}
	for (let k = line.firstGlyph + line.glyphCount - 1; k >= line.firstGlyph; k--) {
		const edge: float32 = layout.glyphs[k].x + layout.glyphs[k].advance;
		if (edge > right) { right = edge; }
		if (layout.glyphs[k].clusterStart) { break; }
	}
	return right;
}

function xOnRow(this layout: TextLayout, li: int32, index: int32): float32 {
	const line: LineBox = layout.lines[li];
	const end: int32 = line.firstGlyph + line.glyphCount;
	for (let k = line.firstGlyph; k < end; k++) {
		if (layout.glyphs[k].index >= index) { return layout.glyphs[k].x; }
	}
	return layout.rowEnd(li);
}

function rowSpans(
	this entry: LabelText,
	li: int32,
	start: int32,
	end: int32,
	highlight: int32,
	ref out: Vec<HighlightSpan>,
): void {
	const count: int32 = entry.layout.lines.length as int32;
	const line: LineBox = entry.layout.lines[li];
	const owned: int32 = li + 1 < count ? entry.layout.lines[li + 1].indexStart : line.indexEnd;
	if (end <= line.indexStart || start >= owned) { return; }
	const tails: boolean = end > line.indexEnd && owned > line.indexEnd;
	if (entry.layout.lineIsBidi(li)) {
		const gap: float32 = entry.style.letterSpacing + SPAN_GAP;
		const tail: float32 = tails ? EMPTY_ROW_WIDTH : 0.0;
		const edges = entry.layout.selectedExtents(li, start, end, gap, tail);
		for (let k: int32 = 0; k + 1 < (edges.length as int32); k += 2) {
			out.push({ highlight: highlight, row: li, x0: edges[k], x1: edges[k + 1] });
		}
		return;
	}
	const lineEnd: float32 = entry.layout.rowEnd(li);
	const x0: float32 = start <= line.indexStart ? line.x : entry.layout.xOnRow(li, start);
	let x1: float32 = end >= line.indexEnd ? lineEnd : entry.layout.xOnRow(li, end);
	if (tails) { x1 = x1 + EMPTY_ROW_WIDTH; }
	if (x1 > x0) { out.push({ highlight: highlight, row: li, x0: x0, x1: x1 }); }
}

function firstRowPast(this layout: TextLayout, index: int32): int32 {
	let lo: int32 = 0;
	let hi: int32 = layout.lines.length as int32;
	while (lo < hi) {
		const mid: int32 = (lo + hi) >> 1;
		if (layout.lines[mid].indexStart <= index) { lo = mid + 1; } else { hi = mid; }
	}
	return lo;
}

function spansOf(
	this entry: LabelText,
	range: TextHighlight,
	highlight: int32,
	ref out: Vec<HighlightSpan>,
): void {
	if (range.length <= 0) { return; }
	const end: int32 = range.start + range.length;
	const from: int32 = Math.max(0, entry.layout.firstRowPast(range.start) - 1);
	const past: int32 = entry.layout.firstRowPast(end - 1);
	for (let li: int32 = from; li < past; li++) {
		entry.rowSpans(li, range.start, end, highlight, out);
	}
}

export function refreshSelection(entry: LabelText): void {
	if (!entry.selectionStale) { return; }
	entry.selectionStale = false;
	const rows: int32 = entry.layout.lines.length as int32;
	const count: int32 = entry.highlights.length as int32;
	let spans: Vec<HighlightSpan> = new Array(0);
	for (let h: int32 = 0; h < count; h++) { entry.spansOf(entry.highlights[h], h, spans); }
	entry.spansOf(entry.selection, count, spans);
	entry.highlightSpans = spans;
	entry.cursorX = entry.cursorIndex == NO_CURSOR || rows == 0
		? 0.0
		: entry.layout.xForIndex(entry.cursorIndex, entry.cursorAffinity);
}
