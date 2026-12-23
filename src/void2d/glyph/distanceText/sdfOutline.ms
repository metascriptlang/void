import { GlyphBox, Vertex, truncInt } from "../../trueType/fontInfo";
import { GlyphFace, PAGE_SDF, SDF_OK, faceAt, state } from "../state";
import { putBox } from "../spans";
import { glyphShape, validFace, void2dGlyphScale } from "../faces/lookup";
import { markDirtyBox } from "../pages/table";
import { SDF_EM, distanceFill } from "../distance";
import { hasCubic } from "../outline";
import { EMPTY_BOX, boxFault, clear5, sdfBitmapBox, tileFault } from "./tile";

function sdfOutlineBox(
	f: GlyphFace,
	glyph: int32,
	vertices: Readonly<Span<Vertex>>,
	scale: float32,
	biasTexels: float32,
): GlyphBox {
	const box = sdfBitmapBox(f, glyph, vertices, scale);
	if (box.x1 <= box.x0) {
		return box;
	}
	const extra: int32 = truncInt(Math.ceil(biasTexels as float64)) + 2;
	return {
		x0: box.x0 - extra,
		y0: box.y0 - extra,
		x1: box.x1 + extra,
		y1: box.y1 + extra,
	};
}

export function void2dGlyphSdfOutlineBox(
	face: int32,
	glyph: int32,
	biasTexels: float32,
	out: Span<int32>,
): void {
	clear5(out, "void2dGlyphSdfOutlineBox");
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
		if (hasCubic(vertices)) {
			out[4] = 1;
		} else {
			putBox(
				out,
				sdfOutlineBox(
					f,
					glyph,
					vertices,
					void2dGlyphScale(face, SDF_EM),
					biasTexels,
				),
			);
		}
	}
}

export function void2dGlyphSdfOutlineRasterize(
	face: int32,
	glyph: int32,
	biasTexels: float32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	const tile = tileFault("SDF outline", face, page, PAGE_SDF, x, y, w, h);
	if (tile != SDF_OK) {
		return tile;
	}
	const p = state.pages[page];
	const f = faceAt(face);
	const vertices = glyphShape(f, glyph);
	let box: GlyphBox = EMPTY_BOX;
	if (vertices.length > 0 && !hasCubic(vertices)) {
		box = sdfOutlineBox(
			f,
			glyph,
			vertices,
			void2dGlyphScale(face, SDF_EM),
			biasTexels,
		);
	}
	const fit = boxFault("SDF outline", box, w, h);
	if (fit != SDF_OK) {
		return fit;
	}
	const at: int32 = y * p.size + x;
	distanceFill(
		vertices,
		void2dGlyphScale(face, SDF_EM),
		0.0,
		box,
		false,
		biasTexels,
		p.texels[at .. p.texels.length],
		p.size,
	);
	state.outlineGenerations++;
	markDirtyBox(p, x, y, w, h);
	return SDF_OK;
}
