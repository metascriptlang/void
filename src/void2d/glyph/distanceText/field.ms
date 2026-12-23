import { GlyphBox, Vertex } from "../../trueType/fontInfo";
import { GlyphFace, PAGE_SDF, SDF_OK, faceAt, state } from "../state";
import { putBox } from "../spans";
import { glyphShape, void2dGlyphScale } from "../faces/lookup";
import { markDirtyBox } from "../pages/table";
import { SDF_EM, SDF_PAD, distanceFill } from "../distance";
import { hasCubic } from "../outline";
import {
	EMPTY_BOX,
	REFUSED,
	bitmapBox,
	boxFault,
	measuredFace,
	paddedBox,
	tileFault,
} from "./tile";

function fieldBox(
	f: GlyphFace,
	glyph: int32,
	vertices: Readonly<Span<Vertex>>,
	scale: float32,
	reach: int32,
): GlyphBox {
	if (vertices.length == 0 || hasCubic(vertices)) {
		return EMPTY_BOX;
	}
	return paddedBox(bitmapBox(f, glyph, vertices, scale, 0.0), SDF_PAD + reach);
}

// `reach` is the texels a field needs past the text's own, for the outline it is biased by.
export function measureField(
	op: string,
	face: int32,
	glyph: int32,
	reach: int32,
	out: Span<int32>,
): void {
	const f = measuredFace(op, face, out);
	if (f == null) {
		return;
	}
	const vertices = glyphShape(f, glyph);
	if (hasCubic(vertices)) {
		out[REFUSED] = 1;
		return;
	}
	putBox(
		out,
		fieldBox(f, glyph, vertices, void2dGlyphScale(face, SDF_EM), reach),
	);
}

export function drawField(
	tile: string,
	face: int32,
	glyph: int32,
	reach: int32,
	bias: float32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	const fault = tileFault(tile, face, page, PAGE_SDF, x, y, w, h);
	if (fault != SDF_OK) {
		return fault;
	}
	const p = state.pages[page];
	const f = faceAt(face);
	const scale = void2dGlyphScale(face, SDF_EM);
	const vertices = glyphShape(f, glyph);
	const box = fieldBox(f, glyph, vertices, scale, reach);
	const fit = boxFault(tile, box, w, h);
	if (fit != SDF_OK) {
		return fit;
	}
	const at: int32 = y * p.size + x;
	distanceFill(
		vertices,
		scale,
		0.0,
		box,
		false,
		bias,
		p.texels[at .. p.texels.length],
		p.size,
	);
	markDirtyBox(p, x, y, w, h);
	return SDF_OK;
}
