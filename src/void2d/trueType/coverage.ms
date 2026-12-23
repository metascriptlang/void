import { u16At } from "./fontInfo";

// stbtt__GetCoverageIndex: `table` is the offset of an OpenType Coverage table; -1 if absent.
export function getCoverageIndex(
	data: Readonly<Span<uint8>>,
	table: int64,
	glyph: int32,
): int32 {
	const format = data.u16At(table);
	if (format == 1) {
		let l: int32 = 0;
		let r: int32 = data.u16At(table + 2) - 1;
		while (l <= r) {
			const m: int32 = (l + r) >> 1;
			const straw = data.u16At(table + 4 + 2 * (m as int64));
			if (glyph < straw) {
				r = m - 1;
			} else if (glyph > straw) {
				l = m + 1;
			} else {
				return m;
			}
		}
	} else if (format == 2) {
		let l: int32 = 0;
		let r: int32 = data.u16At(table + 2) - 1;
		while (l <= r) {
			const m: int32 = (l + r) >> 1;
			const record: int64 = table + 4 + 6 * (m as int64);
			const strawStart = data.u16At(record);
			const strawEnd = data.u16At(record + 2);
			if (glyph < strawStart) {
				r = m - 1;
			} else if (glyph > strawEnd) {
				l = m + 1;
			} else {
				return data.u16At(record + 4) + glyph - strawStart;
			}
		}
	} else {
		return -1;
	}
	return -1;
}

// stbtt__GetGlyphClass: `table` is the offset of a ClassDef table; -1 for an unknown format.
export function getGlyphClass(data: Readonly<Span<uint8>>, table: int64, glyph: int32): int32 {
	const format = data.u16At(table);
	if (format == 1) {
		const startGlyph = data.u16At(table + 2);
		const count = data.u16At(table + 4);
		if (glyph >= startGlyph && glyph < startGlyph + count) {
			return data.u16At(table + 6 + 2 * ((glyph - startGlyph) as int64));
		}
	} else if (format == 2) {
		let l: int32 = 0;
		let r: int32 = data.u16At(table + 2) - 1;
		while (l <= r) {
			const m: int32 = (l + r) >> 1;
			const record: int64 = table + 4 + 6 * (m as int64);
			const strawStart = data.u16At(record);
			const strawEnd = data.u16At(record + 2);
			if (glyph < strawStart) {
				r = m - 1;
			} else if (glyph > strawEnd) {
				l = m + 1;
			} else {
				return data.u16At(record + 4);
			}
		}
	} else {
		return -1;
	}
	return 0;
}
