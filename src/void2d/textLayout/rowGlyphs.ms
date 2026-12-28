import { CellMetrics } from "../nerdFont";
import { fitOrConstrain } from "./cellGrid";
import { SPACE, NEWLINE, TAB } from "./codepoints";
import { NO_GLYPH, LaidGlyph, ShapedText } from "./layout";
import { LineOptions } from "./lineOptions";
import { OBJECT_REPLACEMENT } from "./runs";

export struct LineBreak {
	end: int32;
	next: int32;
}

function breakAt(glyphs: Readonly<Span<LaidGlyph>>, next: int32): LineBreak {
	const end: int32 = glyphs[next - 1].codepoint == SPACE ? next - 1 : next;
	return { end: end, next: next };
}

export function breakAfter(
	shaped: ShapedText, from: int32, to: int32, room: float32, options: LineOptions,
	cellWidths: Readonly<Span<uint8>>,
): LineBreak {
	const whole: LineBreak = { end: to, next: to };
	if (from >= to) { return whole; }
	let delta: float32 = -shaped.glyphs[from].x;
	let candidate: int32 = -1;
	let cluster: int32 = from;
	let inked: boolean = false;
	let cells: int32 = 0;
	for (let k = from; k < to; k++) {
		const g: LaidGlyph = shaped.glyphs[k];
		const value: int32 = g.codepoint;
		if (k > from && inked && shaped.breaks[k]) { candidate = k; }
		if (g.boundary()) { cluster = k; }
		const x: float32 = g.x + delta;
		const advance: float32 = g.rowAdvance(x, shaped.tabStop);
		delta = delta + advance - g.advance;
		cells = cells + cellsOf(shaped.glyphs, k, from, cellWidths);
		const right: float32 = options.forceWidth > 0.0
			? (cells as float32) * options.forceWidth
			: x + advance;
		if (value != SPACE && right > room) {
			if (candidate > from) { return breakAt(shaped.glyphs, candidate); }
			if (options.wordBreak && cluster > from) { return breakAt(shaped.glyphs, cluster); }
		}
		if (value != SPACE) { inked = true; }
	}
	return whole;
}

export function fitsUnbroken(
	shaped: ShapedText, room: float32, cell: float32, cellWidths: Readonly<Span<uint8>>,
): boolean {
	const count: int32 = shaped.glyphs.length as int32;
	let delta: float32 = count > 0 ? -shaped.glyphs[0].x : 0.0;
	let cells: int32 = 0;
	let paragraph: int32 = 0;
	for (let k = 0; k < count; k++) {
		const g: LaidGlyph = shaped.glyphs[k];
		if (g.codepoint == NEWLINE) {
			if (k + 1 < count) { delta = -shaped.glyphs[k + 1].x; }
			cells = 0;
			paragraph = k + 1;
			continue;
		}
		const x: float32 = g.x + delta;
		const advance: float32 = g.rowAdvance(x, shaped.tabStop);
		delta = delta + advance - g.advance;
		cells = cells + cellsOf(shaped.glyphs, k, paragraph, cellWidths);
		const right: float32 = cell > 0.0 ? (cells as float32) * cell : x + advance;
		if (g.codepoint != SPACE && right > room) { return false; }
	}
	return true;
}

export function lineWidthOf(glyphs: Readonly<Span<LaidGlyph>>, first: int32): float32 {
	let width: float32 = 0.0;
	for (let k = first; k < (glyphs.length as int32); k++) {
		const g: LaidGlyph = glyphs[k];
		if (g.codepoint != SPACE &&
			(g.glyph != NO_GLYPH || !g.shapeStart || g.codepoint == OBJECT_REPLACEMENT)) {
			width = g.x + g.advance;
		}
	}
	return width;
}

// Ghostty's coretext.zig:436-512 (b58ef1d67): a cluster's glyph takes its grid column and keeps
// only its own offset from the cluster's shaped start, so an earlier glyph's advance never moves
// a later cell. A base is a grapheme's first glyph, a combining mark keeps its offset from it.
export function forceCells(
	glyphs: Span<LaidGlyph>, first: int32, cell: float32, cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): float32 {
	let cells: int32 = 0;
	let head: int32 = first;
	let headCells: int32 = 0;
	let lastShaped: float32 = 0.0;
	let lastActual: float32 = 0.0;
	for (let k = first; k < (glyphs.length as int32); k++) {
		const shaped: float32 = glyphs[k].x;
		if (glyphs[k].clusterStart || k == first) {
			glyphs[head].advance = ((cells - headCells) as float32) * cell;
			head = k;
			headCells = cells;
			glyphs[k].x = (cells as float32) * cell;
			lastShaped = shaped;
			lastActual = glyphs[k].x;
		} else {
			glyphs[k].x = lastActual + (shaped - lastShaped);
		}
		cells = cells + cellsOf(glyphs, k, first, cellWidths);
	}
	if (head < (glyphs.length as int32)) {
		glyphs[head].advance = ((cells - headCells) as float32) * cell;
	}
	fitClusters(glyphs, first, cell, cellWidths, constraintWidths, box);
	return (cells as float32) * cell;
}

function fitClusters(
	glyphs: Span<LaidGlyph>, first: int32, cell: float32, cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): void {
	let head: int32 = first;
	let cells: int32 = 0;
	const total: int32 = glyphs.length as int32;
	for (let k = first; k < total; k++) {
		if (k > first && glyphs[k].boundary()) {
			fitOrConstrain(glyphs, head, k, cells, cell, constraintWidths, box);
			head = k;
			cells = 0;
		}
		cells = cells + cellsOf(glyphs, k, first, cellWidths);
	}
	if (head < total) { fitOrConstrain(glyphs, head, total, cells, cell, constraintWidths, box); }
}

// Ghostty shapes with each codepoint's grid column as its cluster (font/shape.zig Cell.x) and
// Zed starts a run at each cell's column (terminal_element.rs): the terminal's grid decides how
// many cells a cluster takes, so never derive it here from a Unicode width table.
function cellsOf(
	glyphs: Readonly<Span<LaidGlyph>>, k: int32, first: int32, cellWidths: Readonly<Span<uint8>>,
): int32 {
	const g: LaidGlyph = glyphs[k];
	if ((cellWidths.length as int32) == 0) { return g.clusterStart || k == first ? 1 : 0; }
	if (k > first && glyphs[k - 1].byteStart == g.byteStart) { return 0; }
	let cells: int32 = 0;
	for (let b = g.byteStart; b < g.byteEnd; b++) { cells = cells + (cellWidths[b] as int32); }
	return cells;
}

export function pushLine(
	shaped: ShapedText,
	from: int32,
	end: int32,
	lineIndex: int32,
	ref out: Vec<LaidGlyph>,
): void {
	if (from >= end) { return; }
	let delta: float32 = -shaped.glyphs[from].x;
	const first: int32 = out.length as int32;
	out.length = first + end - from;
	for (let k = from; k < end; k++) {
		const g: LaidGlyph = shaped.glyphs[k];
		const x: float32 = g.x + delta;
		const advance: float32 = g.rowAdvance(x, shaped.tabStop);
		delta = delta + advance - g.advance;
		out[first + k - from] = { ...g, x: x, advance: advance, line: lineIndex };
	}
}

export function boundary(this g: LaidGlyph): boolean {
	return g.clusterStart && g.shapeStart;
}

function rowAdvance(this g: LaidGlyph, x: float32, stop: float32): float32 {
	if (g.codepoint != TAB || stop <= 0.0) { return g.advance; }
	const next: float32 = ((Math.floor(x / stop) as float32) + 1.0) * stop;
	return next - x;
}
