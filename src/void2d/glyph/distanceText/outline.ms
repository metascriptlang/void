import { GlyphBox, Vertex, truncInt } from "../../trueType/fontInfo";
import { GlyphFace, PAGE_COVERAGE, SDF_OK, faceAt, state } from "../state";
import { putBox } from "../spans";
import { glyphShape, void2dGlyphScale } from "../faces/lookup";
import { markDirtyBox } from "../pages/table";
import { distanceFill } from "../distance";
import { Flattened, flattenCubics } from "../flatten";
import { hasCubic } from "../outline";
import {
	EMPTY_BOX,
	bitmapBox,
	boxFault,
	measuredFace,
	paddedBox,
	tileFault,
} from "./tile";

function outlineBox(
	f: GlyphFace,
	glyph: int32,
	vertices: Readonly<Span<Vertex>>,
	scale: float32,
	shiftX: float32,
	widthPx: float32,
): GlyphBox {
	if (vertices.length == 0) {
		return EMPTY_BOX;
	}
	return paddedBox(
		bitmapBox(f, glyph, vertices, scale, shiftX),
		truncInt(Math.ceil(widthPx as float64)) + 1,
	);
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
	const f = measuredFace("void2dGlyphOutlineBox", face, out);
	if (f == null) {
		return;
	}
	const scale = void2dGlyphScale(face, sizePx);
	putBox(
		out,
		outlineBox(f, glyph, glyphShape(f, glyph), scale, shiftX, widthPx),
	);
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
	const box = outlineBox(f, glyph, vertices, scale, shiftX, widthPx);
	const fit = boxFault("outline", box, w, h);
	if (fit != SDF_OK) {
		return fit;
	}
	const at: int32 = y * p.size + x;
	const flat: Flattened = hasCubic(vertices)
		? flattenCubics(vertices, 0.35 / scale)
		: { vertices, grid: 1 };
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
	state.outlineGenerations++;
	markDirtyBox(p, x, y, w, h);
	return SDF_OK;
}
