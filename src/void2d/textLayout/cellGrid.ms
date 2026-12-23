import { TextStyle } from "../textStyle";
import {
	faceMetrics,
	FaceMetrics,
	isSpriteFace,
	glyphInkBox,
	faceHeights,
	hasColourTables,
	colourTileBox,
	ColourTileBox,
	ColourGlyph,
} from "../face";
import { isFontFace } from "../font";
import { CellMetrics, InkBox, cellConstraint, constrainInk, uniformEquivalent } from "../nerdFont";
import { NO_GLYPH, LaidGlyph } from "./layout";
import { LineOptions } from "./lineOptions";

// WezTerm's glyphcache.rs:747-790 (e2a98e1): a shaped cluster whose ink is wider than its cells
// plus a quarter cell shrinks about its origin, its offsets with it. A glyph of the base font
// (font_idx == 0) scales by 1 / cells, which keeps a one-cell cluster whole; any other face
// shrinks to the width. The cluster is the shaper's (harfbuzz.rs:795-809), so a ligature owns
// the cells of the graphemes it consumed.
const OVERFLOW_CELLS: float32 = 0.25;

function colourInk(g: LaidGlyph): [float32, float32, float32, float32] | null {
	if (!hasColourTables(g.face)) { return null; }
	const tile: ColourTileBox = colourTileBox(g.face, g.glyph, g.size);
	if (tile.glyph != ColourGlyph.Present) { return null; }
	return [
		tile.left as float32, tile.top as float32, tile.right as float32, tile.bottom as float32,
	];
}

function inkExtent(g: LaidGlyph): [float32, float32] {
	const box = colourInk(g) ?? glyphInkBox(g.face, g.glyph, g.size);
	return [box[0], box[2]];
}

function fitCluster(
	glyphs: Span<LaidGlyph>, head: int32, end: int32, cells: int32, cell: float32,
): void {
	if (isSpriteFace(glyphs[head].face)) { return; }
	const origin: float32 = glyphs[head].x;
	let inked: boolean = false;
	let left: float32 = 0.0;
	let right: float32 = 0.0;
	for (let k = head; k < end; k++) {
		if (glyphs[k].glyph == NO_GLYPH) { continue; }
		const [inkLeft, inkRight] = inkExtent(glyphs[k]);
		if (!(inkRight > inkLeft)) { continue; }
		const at: float32 = glyphs[k].x - origin + glyphs[k].offsetX;
		if (!inked || at + inkLeft < left) { left = at + inkLeft; }
		if (!inked || at + inkRight > right) { right = at + inkRight; }
		inked = true;
	}
	const held: float32 = Math.max(cells, 1) as float32;
	const room: float32 = (held + OVERFLOW_CELLS) * cell;
	if (!inked || right - left <= room) { return; }
	const fit: float32 = isFontFace(glyphs[head].face)
		? 1.0 / held
		: room / (right - left);
	for (let k = head; k < end; k++) {
		glyphs[k].size = glyphs[k].size * fit;
		glyphs[k].offsetX = glyphs[k].offsetX * fit;
		glyphs[k].offsetY = glyphs[k].offsetY * fit;
		glyphs[k].x = origin + (glyphs[k].x - origin) * fit;
	}
}

export function fitOrConstrain(
	glyphs: Span<LaidGlyph>, head: int32, end: int32, cells: int32, cell: float32,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): void {
	const constrained: boolean = (constraintWidths.length as int32) != 0 &&
		constrainCluster(glyphs, head, end, constraintWidths, box);
	if (!constrained) { fitCluster(glyphs, head, end, cells, cell); }
}

const INK_PROBE_SIZE: float32 = 1024.0;

function preciseInk(g: LaidGlyph): [float32, float32, float32, float32] {
	const colour = colourInk(g);
	if (colour != null) { return colour; }
	const box = glyphInkBox(g.face, g.glyph, INK_PROBE_SIZE);
	const k: float32 = g.size / INK_PROBE_SIZE;
	return [box[0] * k, box[1] * k, box[2] * k, box[3] * k];
}

// Ghostty's generic.zig:3488-3500 and coretext.zig:340-390 (b58ef1d67): the glyph's ink box is
// resized and aligned into its constraint's cells, then the shaper's own offset is added on top.
function constrainCluster(
	glyphs: Span<LaidGlyph>, head: int32, end: int32,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): boolean {
	const g: LaidGlyph = glyphs[head];
	if (g.glyph == NO_GLYPH || g.byteEnd <= g.byteStart || g.size <= 0.0 || isSpriteFace(g.face)) {
		return false;
	}
	const cells: int32 = constraintWidths[g.byteStart] as int32;
	if (cells == 0) { return false; }
	const constraint = cellConstraint(g.codepoint);
	if (constraint == null) { return false; }
	for (let k = head + 1; k < end; k++) {
		if (glyphs[k].glyph != NO_GLYPH) { return false; }
	}
	const [left, top, right, bottom] = preciseInk(g);
	if (!(right > left && bottom > top)) { return false; }
	const ink: InkBox = {
		x: left, y: box.baseline - bottom, width: right - left, height: bottom - top,
	};
	const placed: InkBox = constrainInk(uniformEquivalent(constraint), ink, box, cells);
	const k: float32 = placed.width / ink.width;
	glyphs[head].size = g.size * k;
	glyphs[head].offsetX = g.offsetX + placed.x - left * k;
	glyphs[head].offsetY = g.offsetY + (box.baseline - placed.y - placed.height) - top * k;
	return true;
}

const NO_CELL_BOX: CellMetrics = {
	cell: 0.0, height: 0.0, baseline: 0.0, iconHeight: 0.0, iconHeightSingle: 0.0,
};

function cellBoxOf(face: int32, size: float32, metrics: FaceMetrics, cell: float32): CellMetrics {
	const height: float32 = metrics.ascent + metrics.descent + metrics.lineGap;
	const heights = faceHeights(face);
	const capHeight: float32 =
		heights.capHeight > 0.0 ? heights.capHeight : heights.capHeightEstimate;
	const cap: float32 = capHeight * size;
	return {
		cell: cell,
		height: height,
		baseline: metrics.descent + metrics.lineGap,
		iconHeight: height,
		iconHeightSingle: (2.0 * cap + height) / 3.0,
	};
}

export function mismatchedCells(bytes: int32, cellWidths: Readonly<Span<uint8>>): boolean {
	const widths: int32 = cellWidths.length as int32;
	if (widths == 0 || widths == bytes) { return false; }
	console.log(
		`void2d: cell widths cover ${widths} bytes, the text has ${bytes}; ` +
		`laid out one cell per cluster`,
	);
	return true;
}

export function mismatchedConstraints(
	bytes: int32, constraintWidths: Readonly<Span<uint8>>,
): boolean {
	const constrained: int32 = constraintWidths.length as int32;
	if (constrained == 0 || constrained == bytes) { return false; }
	console.log(
		`void2d: constraint widths cover ${constrained} bytes, the text has ${bytes}; ` +
		`drawn with no constraints`,
	);
	return true;
}

export function constraintBox(
	primary: int32, style: TextStyle, options: LineOptions, constraintWidths: Readonly<Span<uint8>>,
): CellMetrics {
	if ((constraintWidths.length as int32) == 0) { return NO_CELL_BOX; }
	return cellBoxOf(primary, style.size, faceMetrics(primary, style.size), options.forceWidth);
}
