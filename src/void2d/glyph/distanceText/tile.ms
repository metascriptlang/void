import { GlyphBox, Vertex } from "../../trueType/fontInfo";
import { getGlyphBitmapBoxSubpixel } from "../../trueType/rasterize";
import {
	GlyphFace,
	SDF_BAD_HANDLE,
	SDF_BOX_MISMATCH,
	SDF_OK,
	SDF_OUTSIDE_PAGE,
	SDF_WRONG_PAGE_KIND,
	faceAt,
	state,
} from "../state";
import { needSlots } from "../spans";
import { isSynthetic, validFace } from "../faces/lookup";
import { holdsBox, holdsKind, validPage } from "../pages/table";
import { shapeBox } from "../outline";

export const EMPTY_BOX: GlyphBox = { x0: 0, y0: 0, x1: 0, y1: 0 };
// The fifth value of a box: 1 when no distance tile can draw the glyph.
export const REFUSED: int32 = 4;

export function paddedBox(box: GlyphBox, pad: int32): GlyphBox {
	if (box.x0 == box.x1 || box.y0 == box.y1) {
		return EMPTY_BOX;
	}
	return {
		x0: box.x0 - pad,
		y0: box.y0 - pad,
		x1: box.x1 + pad,
		y1: box.y1 + pad,
	};
}

export function bitmapBox(
	f: GlyphFace,
	glyph: int32,
	vertices: Readonly<Span<Vertex>>,
	scale: float32,
	shiftX: float32,
): GlyphBox {
	if (isSynthetic(f)) {
		return shapeBox(vertices, scale, shiftX);
	}
	return getGlyphBitmapBoxSubpixel(f.info, glyph, scale, scale, shiftX, 0.0);
}

export function hasOutlines(this f: GlyphFace): boolean {
	return !f.sprite && f.platform == null;
}

// The face to measure a tile of, after clearing `out`; none when its glyphs have no outlines here.
export function measuredFace(
	op: string,
	face: int32,
	out: Span<int32>,
): GlyphFace | null {
	needSlots(op, out.length as int64, 5);
	out[0 .. 5].fill(0);
	if (!validFace(face)) {
		return null;
	}
	const f = faceAt(face);
	if (!f.hasOutlines()) {
		out[REFUSED] = 1;
		return null;
	}
	return f;
}

export function tileFault(
	tile: string,
	face: int32,
	page: int32,
	kind: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	if (
		!validFace(face) ||
		!faceAt(face).hasOutlines() ||
		!validPage(page) ||
		w <= 0 ||
		h <= 0
	) {
		return SDF_BAD_HANDLE;
	}
	const p = state.pages[page];
	if (!p.holdsKind(kind, "an", tile)) {
		return SDF_WRONG_PAGE_KIND;
	}
	return p.holdsBox(tile, x, y, w, h) ? SDF_OK : SDF_OUTSIDE_PAGE;
}

export function boxFault(tile: string, box: GlyphBox, w: int32, h: int32): int32 {
	if (box.x1 - box.x0 == w && box.y1 - box.y0 == h) {
		return SDF_OK;
	}
	console.error(
		`void2d: ${tile} tile ${w}x${h} does not match the glyph's ` +
			`${box.x1 - box.x0}x${box.y1 - box.y0} box`,
	);
	return SDF_BOX_MISMATCH;
}
