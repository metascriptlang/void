import { GlyphBox } from "../../trueType/fontInfo";
import { getGlyphSDF } from "../../trueType/sdf";
import { PAGE_SDF, SDF_OK, faceAt, state } from "../state";
import { putBox } from "../spans";
import { glyphShape, isSynthetic, validFace, void2dGlyphScale } from "../faces/lookup";
import { markDirtyBox, validPage } from "../pages/table";
import { SDF_DIST_SCALE, SDF_EDGE, SDF_EM, SDF_PAD, distanceFill } from "../distance";
import { hasCubic } from "../outline";
import { EMPTY_BOX, boxFault, clear5, sdfBitmapBox, tileFault } from "./tile";

export function void2dGlyphSdfGenerations(): uint32 {
	return state.sdfGenerations;
}

export function void2dGlyphSdfBox(
	face: int32,
	glyph: int32,
	out: Span<int32>,
): void {
	clear5(out, "void2dGlyphSdfBox");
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
				sdfBitmapBox(f, glyph, vertices, void2dGlyphScale(face, SDF_EM)),
			);
		}
	}
}

export function void2dGlyphSdfRasterize(
	face: int32,
	glyph: int32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	const tile = tileFault("SDF", face, page, PAGE_SDF, x, y, w, h);
	if (tile != SDF_OK) {
		return tile;
	}
	const p = state.pages[page];
	const f = faceAt(face);
	const vertices = glyphShape(f, glyph);
	let box: GlyphBox = EMPTY_BOX;
	if (vertices.length > 0 && !hasCubic(vertices)) {
		box = sdfBitmapBox(f, glyph, vertices, void2dGlyphScale(face, SDF_EM));
	}
	const fit = boxFault("SDF", box, w, h);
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
		0.0,
		p.texels[at .. p.texels.length],
		p.size,
	);
	state.sdfGenerations++;
	markDirtyBox(p, x, y, w, h);
	return SDF_OK;
}

export function void2dGlyphSdfStbDiff(
	face: int32,
	glyph: int32,
	page: int32,
	x: int32,
	y: int32,
): int32 {
	if (
		!validFace(face) ||
		!validPage(page) ||
		isSynthetic(state.faces[face]) ||
		state.faces[face].sprite ||
		state.faces[face].platform != null
	) {
		return -2;
	}
	const p = state.pages[page];
	const reference = getGlyphSDF(
		state.faces[face].info,
		void2dGlyphScale(face, SDF_EM),
		glyph,
		SDF_PAD,
		SDF_EDGE as uint8,
		SDF_DIST_SCALE,
	);
	if (reference == null) {
		return -1;
	}
	let differing: int32 = 0;
	for (let row: int32 = 0; row < reference.height; row++) {
		for (let col: int32 = 0; col < reference.width; col++) {
			const at: int32 = (y + row) * p.size + (x + col);
			if (p.texels[at] != reference.data[row * reference.width + col]) {
				differing++;
			}
		}
	}
	let box: Vec<int32> = [0, 0, 0, 0, 0];
	void2dGlyphSdfBox(face, glyph, box);
	if (
		box[0] != reference.xoff ||
		box[1] != reference.yoff ||
		box[2] - box[0] != reference.width ||
		box[3] - box[1] != reference.height
	) {
		differing = -3;
	}
	return differing;
}
