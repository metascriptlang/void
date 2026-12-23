import { GlyphBox, truncInt } from "../../trueType/fontInfo";
import { PAGE_COVERAGE, SDF_OK, faceAt, state } from "../state";
import { putBox } from "../spans";
import { glyphShape, validFace, void2dGlyphScale } from "../faces/lookup";
import { markDirtyBox } from "../pages/table";
import { distanceFill } from "../distance";
import { flattenCubics } from "../flatten";
import { hasCubic } from "../outline";
import { EMPTY_BOX, bitmapBox, boxFault, clear5, paddedBox, tileFault } from "./tile";

function outlinePad(widthPx: float32): int32 {
	return truncInt(Math.ceil(widthPx as float64)) + 1;
}

export function void2dGlyphOutlineGenerations(): uint32 {
	return state.outlineGenerations;
}

export function void2dGlyphOutlineBox(
	face: int32,
	glyph: int32,
	sizePx: float32,
	shiftX: float32,
	widthPx: float32,
	out: Span<int32>,
): void {
	clear5(out, "void2dGlyphOutlineBox");
	if (!validFace(face)) {
		return;
	}
	const f = faceAt(face);
	if (f.sprite || f.platform != null) {
		out[4] = 1;
		return;
	}
	const vertices = glyphShape(f, glyph);
	if (vertices.length > 0) {
		putBox(
			out,
			paddedBox(
				bitmapBox(f, glyph, vertices, void2dGlyphScale(face, sizePx), shiftX),
				outlinePad(widthPx),
			),
		);
	}
}

export function void2dGlyphOutlineRasterize(
	face: int32,
	glyph: int32,
	sizePx: float32,
	shiftX: float32,
	widthPx: float32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	const tile = tileFault("outline", face, page, PAGE_COVERAGE, x, y, w, h);
	if (tile != SDF_OK) {
		return tile;
	}
	const p = state.pages[page];
	const f = faceAt(face);
	const scale = void2dGlyphScale(face, sizePx);
	const vertices = glyphShape(f, glyph);
	let box: GlyphBox = EMPTY_BOX;
	if (vertices.length > 0) {
		box = paddedBox(
			bitmapBox(f, glyph, vertices, scale, shiftX),
			outlinePad(widthPx),
		);
	}
	const fit = boxFault("outline", box, w, h);
	if (fit != SDF_OK) {
		return fit;
	}
	const at: int32 = y * p.size + x;
	if (hasCubic(vertices)) {
		const flat = flattenCubics(vertices, 0.35 / scale);
		distanceFill(
			flat.vertices,
			scale / (flat.grid as float32),
			shiftX,
			box,
			true,
			widthPx,
			p.texels[at .. p.texels.length],
			p.size,
		);
	} else {
		distanceFill(
			vertices,
			scale,
			shiftX,
			box,
			true,
			widthPx,
			p.texels[at .. p.texels.length],
			p.size,
		);
	}
	state.outlineGenerations++;
	markDirtyBox(p, x, y, w, h);
	return SDF_OK;
}
