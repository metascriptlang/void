import { clearReason, fail } from "./reason";
import { COLOUR_OK, COLOUR_NONE, ColourFace } from "./face";
import { rd16, tableSpan } from "./reader";
import { findTable } from "./sfnt";
import { chooseIndex } from "./cmap";
import { openCblc } from "./cbdt";
import { openSbix } from "./sbix";
import { openColr } from "./colr";

const MAX_TABLES: int32 = 256;

export class ColourFaceOpened {
	status: int32 = COLOUR_NONE;
	face: ColourFace | null = null;
}

export function colourFaceOpen(
	bytes: uint8[],
	fontStart: int64,
): ColourFaceOpened {
	const result = new ColourFaceOpened();
	clearReason();
	const length = bytes.length as int64;
	if (fontStart > length || length - fontStart < 12) {
		result.status = fail("the file is shorter than an sfnt header");
		return result;
	}
	const start = fontStart as int32;
	const tables =
		((bytes[start + 4] as int32) << 8) | (bytes[start + 5] as int32);
	if (tables == 0 || tables > MAX_TABLES) {
		result.status = fail(`the table directory counts ${tables} tables`);
		return result;
	}
	if (length - fontStart - 12 < 16 * (tables as int64)) {
		result.status = fail("the table directory runs past the end of the file");
		return result;
	}
	const face = new ColourFace(length);
	const dir = fontStart + 12;
	face.cmap = findTable(face, bytes, dir, tables, "cmap");
	face.head = findTable(face, bytes, dir, tables, "head");
	face.hhea = findTable(face, bytes, dir, tables, "hhea");
	face.hmtx = findTable(face, bytes, dir, tables, "hmtx");
	face.maxp = findTable(face, bytes, dir, tables, "maxp");
	face.glyf = findTable(face, bytes, dir, tables, "glyf");
	face.loca = findTable(face, bytes, dir, tables, "loca");
	face.cff = findTable(face, bytes, dir, tables, "CFF ");
	face.cblc = findTable(face, bytes, dir, tables, "CBLC");
	face.cbdt = findTable(face, bytes, dir, tables, "CBDT");
	face.sbix = findTable(face, bytes, dir, tables, "sbix");
	face.colr = findTable(face, bytes, dir, tables, "COLR");
	face.cpal = findTable(face, bytes, dir, tables, "CPAL");
	let status = COLOUR_NONE;
	if (face.cblc.found != face.cbdt.found) {
		status = fail(
			`${face.cblc.found ? "CBLC" : "CBDT"} is present without ${face.cblc.found ? "CBDT" : "CBLC"}`,
		);
	} else if (face.cblc.found || face.sbix.found || face.colr.found) {
		status = COLOUR_OK;
	}
	if (status == COLOUR_OK) {
		const m = tableSpan(bytes, face.maxp);
		face.numGlyphs = rd16(m, 4);
		if (!face.maxp.found || m.bad) {
			status = fail("a colour font needs a maxp with a glyph count");
		} else if (!face.cmap.found) {
			status = fail("a colour font without cmap");
		}
	}
	if (status == COLOUR_OK && face.cblc.found) {
		status = openCblc(face, bytes);
	}
	if (status == COLOUR_OK && face.sbix.found) {
		status = openSbix(face, bytes);
	}
	if (status == COLOUR_OK && face.colr.found) {
		status = openColr(face, bytes);
	}
	if (status == COLOUR_OK) {
		status = chooseIndex(face, bytes);
	}
	result.status = status;
	if (status == COLOUR_OK) {
		result.face = face;
	}
	return result;
}
