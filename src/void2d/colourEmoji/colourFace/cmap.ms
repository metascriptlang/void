import { fail } from "./reason";
import { COLOUR_OK, ColourFace } from "./face";
import { rd16, rd32, tableSpan } from "./reader";

export function chooseIndex(face: ColourFace, bytes: uint8[]): int32 {
	const c = tableSpan(bytes, face.cmap);
	const records = rd16(c, 2);
	let chosen: int64 = 0;
	for (let i: int32 = 0; i < records; i++) {
		const record: int64 = 4 + 8 * (i as int64);
		const platform = rd16(c, record);
		const encoding = rd16(c, record + 2);
		const offset = rd32(c, record + 4);
		if (c.bad) {
			return fail("cmap is cut off inside its encoding records");
		}
		if (platform == 3 && (encoding == 1 || encoding == 10)) {
			chosen = offset;
		}
		if (platform == 0 && encoding != 5) {
			chosen = offset;
		}
	}
	if (chosen == 0) {
		return fail("cmap has no Unicode subtable");
	}
	const format = rd16(c, chosen);
	if (c.bad) {
		return fail("the cmap subtable lies outside the table");
	}
	match (format) {
		4 => {
			const segments: int64 = rd16(c, chosen + 6) / 2;
			if (c.bad || chosen + 16 + 8 * segments > c.n) {
				return fail("cmap format 4 segments run past the table");
			}
		},
		12 => {
			const groups = rd32(c, chosen + 12);
			if (c.bad || chosen + 16 + 12 * groups > c.n) {
				return fail("cmap format 12 groups run past the table");
			}
		},
		_ => {
			return fail(
				`cmap format ${format} is not read for a colour font (4 and 12 are)`,
			);
		},
	};
	face.index = chosen;
	face.indexFormat = format;
	return COLOUR_OK;
}

export function colourFaceGlyphIndex(
	face: ColourFace | null,
	bytes: uint8[],
	codepoint: int32,
): int32 {
	if (face == null || codepoint < 0 || face.index == 0) {
		return 0;
	}
	const c = tableSpan(bytes, face.cmap);
	const at = face.index;
	let glyph: int64 = 0;
	if (face.indexFormat == 4) {
		if (codepoint > 0xFFFF) {
			return 0;
		}
		const count: int64 = rd16(c, at + 6) / 2;
		const ends = at + 14;
		const starts = ends + 2 * count + 2;
		const deltas = starts + 2 * count;
		const ranges = deltas + 2 * count;
		let lo: int64 = 0;
		let hi: int64 = count;
		while (lo < hi) {
			const mid = (lo + hi) / 2;
			if (rd16(c, ends + 2 * mid) < codepoint) {
				lo = mid + 1;
			} else {
				hi = mid;
			}
		}
		if (lo == count) {
			return 0;
		}
		const start = rd16(c, starts + 2 * lo);
		if (codepoint < start) {
			return 0;
		}
		const delta = rd16(c, deltas + 2 * lo);
		const range = rd16(c, ranges + 2 * lo);
		if (range == 0) {
			glyph = (codepoint + delta) & 0xFFFF;
		} else {
			const slot = ranges + 2 * lo + range + 2 * (codepoint - start);
			const raw = rd16(c, slot);
			glyph = raw != 0 ? (raw + delta) & 0xFFFF : 0;
		}
	} else {
		const groups = rd32(c, at + 12);
		let lo: int64 = 0;
		let hi: int64 = groups;
		while (lo < hi) {
			const mid = lo + (hi - lo) / 2;
			const group = at + 16 + 12 * mid;
			if (rd32(c, group + 4) < codepoint) {
				lo = mid + 1;
			} else {
				hi = mid;
			}
		}
		if (lo == groups) {
			return 0;
		}
		const group = at + 16 + 12 * lo;
		const start = rd32(c, group);
		if (codepoint < start) {
			return 0;
		}
		glyph = (rd32(c, group + 8) + (codepoint - start)) & 0xFFFFFFFF;
	}
	if (c.bad || glyph >= face.numGlyphs) {
		return 0;
	}
	return glyph as int32;
}
