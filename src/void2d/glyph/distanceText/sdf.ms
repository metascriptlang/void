import { getGlyphSDF } from "../../trueType/sdf";
import { SDF_OK, faceAt, state } from "../state";
import { isSynthetic, validFace, void2dGlyphScale } from "../faces/lookup";
import { validPage } from "../pages/table";
import { SDF_DIST_SCALE, SDF_EDGE, SDF_EM, SDF_PAD } from "../distance";
import { drawField, measureField } from "./field";
import { hasOutlines } from "./tile";

export function void2dGlyphSdfGenerations(): uint32 {
	return state.sdfGenerations;
}

export function void2dGlyphSdfBox(
	face: int32,
	glyph: int32,
	out: Span<int32>,
): void {
	measureField("void2dGlyphSdfBox", face, glyph, 0, out);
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
	const fault = drawField("SDF", face, glyph, 0, 0.0, page, x, y, w, h);
	if (fault == SDF_OK) {
		state.sdfGenerations++;
	}
	return fault;
}

export function void2dGlyphSdfStbDiff(
	face: int32,
	glyph: int32,
	page: int32,
	x: int32,
	y: int32,
): int32 {
	if (!validFace(face) || !validPage(page)) {
		return -2;
	}
	const f = faceAt(face);
	if (isSynthetic(f) || !f.hasOutlines()) {
		return -2;
	}
	const p = state.pages[page];
	const reference = getGlyphSDF(
		f.info,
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
