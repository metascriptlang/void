import { fail } from "./reason";
import { COLOUR_OK, Table, NO_TABLE, ColourFace } from "./face";
import { Rd, rd16, rd32, tableSpan } from "./reader";

export class ColourSfnt {
	head: int64 = 0;
	hhea: int64 = 0;
	hmtx: int64 = 0;
	hmtxLength: int64 = 0;
	numGlyphs: int32 = 0;
	outlines: boolean = false;
}

export function findTable(
	face: ColourFace,
	bytes: uint8[],
	directory: int64,
	tables: int32,
	tag: string,
): Table {
	for (let i: int32 = 0; i < tables; i++) {
		const at = (directory + 16 * (i as int64)) as int32;
		let same = true;
		for (let k: int32 = 0; k < 4; k++) {
			if ((bytes[at + k] as int32) != tag.charCodeAt(k)) {
				same = false;
			}
		}
		if (!same) {
			continue;
		}
		const r = new Rd(bytes, 0, face.length);
		const offset = rd32(r, (at + 8) as int64);
		const length = rd32(r, (at + 12) as int64);
		if (offset > face.length || length > face.length - offset) {
			continue;
		}
		return { offset: offset, length: length, found: true };
	}
	return NO_TABLE;
}

export function colourFaceSfnt(
	face: ColourFace,
	bytes: uint8[],
	out: ColourSfnt,
): int32 {
	out.head = 0;
	out.hhea = 0;
	out.hmtx = 0;
	out.hmtxLength = 0;
	out.numGlyphs = 0;
	out.outlines = false;
	if (!face.head.found || !face.hhea.found || !face.hmtx.found) {
		return fail("a colour font needs head, hhea and hmtx");
	}
	if (face.head.length < 54) {
		return fail("head is shorter than 54 bytes");
	}
	if (face.hhea.length < 36) {
		return fail("hhea is shorter than 36 bytes");
	}
	const h = tableSpan(bytes, face.hhea);
	const longMetrics = rd16(h, 34);
	let need: int64 = 4 * (longMetrics as int64);
	if (longMetrics < face.numGlyphs) {
		need += 2 * ((face.numGlyphs as int64) - (longMetrics as int64));
	}
	if (longMetrics == 0 || face.hmtx.length < need) {
		return fail("hmtx holds fewer metrics than hhea and maxp promise");
	}
	const head = tableSpan(bytes, face.head);
	if (rd32(head, 12) != 0x5F0F3CF5) {
		return fail("head has a bad magic number");
	}
	if (rd16(head, 18) == 0) {
		return fail("head has unitsPerEm 0");
	}
	out.head = face.head.offset;
	out.hhea = face.hhea.offset;
	out.hmtx = face.hmtx.offset;
	out.hmtxLength = face.hmtx.length;
	out.numGlyphs = face.numGlyphs;
	out.outlines = face.glyf.found || face.cff.found;
	return COLOUR_OK;
}
