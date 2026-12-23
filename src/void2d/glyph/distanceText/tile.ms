import { GlyphBox, Vertex } from "../../trueType/fontInfo";
import { getGlyphBitmapBoxSubpixel } from "../../trueType/rasterize";
import {
	GlyphFace,
	SDF_BAD_HANDLE,
	SDF_BOX_MISMATCH,
	SDF_OK,
	SDF_OUTSIDE_PAGE,
	SDF_WRONG_PAGE_KIND,
	state,
} from "../state";
import { needSlots } from "../spans";
import { isSynthetic, validFace } from "../faces/lookup";
import { pageKindName, tileOutside, validPage } from "../pages/table";
import { SDF_PAD } from "../distance";
import { shapeBox } from "../outline";

export const EMPTY_BOX: GlyphBox = { x0: 0, y0: 0, x1: 0, y1: 0 };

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

function noTileKind(face: int32): boolean {
	return (
		!validFace(face) ||
		state.faces[face].sprite ||
		state.faces[face].platform != null
	);
}

export function sdfBitmapBox(
	f: GlyphFace,
	glyph: int32,
	vertices: Readonly<Span<Vertex>>,
	scale: float32,
): GlyphBox {
	return paddedBox(bitmapBox(f, glyph, vertices, scale, 0.0), SDF_PAD);
}

export function clear5(out: Span<int32>, op: string): void {
	needSlots(op, out.length as int64, 5);
	for (let i: int32 = 0; i < 5; i++) {
		out[i] = 0;
	}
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
	if (noTileKind(face) || !validPage(page) || w <= 0 || h <= 0) {
		return SDF_BAD_HANDLE;
	}
	const p = state.pages[page];
	if (p.kind != kind) {
		console.error(
			`void2d: an ${tile} tile was aimed at a ${pageKindName(p.kind)} page`,
		);
		return SDF_WRONG_PAGE_KIND;
	}
	if (tileOutside(p, x, y, w, h)) {
		console.error(
			`void2d: ${tile} tile ${w}x${h} at (${x},${y}) falls outside its ${p.size} page`,
		);
		return SDF_OUTSIDE_PAGE;
	}
	return SDF_OK;
}

export function boxFault(tile: string, box: GlyphBox, w: int32, h: int32): int32 {
	if (box.x1 - box.x0 != w || box.y1 - box.y0 != h) {
		console.error(
			`void2d: ${tile} tile ${w}x${h} does not match the glyph's ` +
				`${box.x1 - box.x0}x${box.y1 - box.y0} box`,
		);
		return SDF_BOX_MISMATCH;
	}
	return SDF_OK;
}
