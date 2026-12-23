import { u16At } from "./fontInfo";

function recordCovering(
	data: Readonly<Span<uint8>>,
	records: int64,
	count: int32,
	stride: int64,
	lastAt: int64,
	glyph: int32,
): int32 {
	let l: int32 = 0;
	let r: int32 = count - 1;
	while (l <= r) {
		const m: int32 = (l + r) >> 1;
		const record: int64 = records + stride * (m as int64);
		if (glyph < data.u16At(record)) {
			r = m - 1;
		} else if (glyph > data.u16At(record + lastAt)) {
			l = m + 1;
		} else {
			return m;
		}
	}
	return -1;
}

// stbtt__GetCoverageIndex: `table` is the offset of an OpenType Coverage table; -1 if absent.
export function getCoverageIndex(
	data: Readonly<Span<uint8>>,
	table: int64,
	glyph: int32,
): int32 {
	const count = data.u16At(table + 2);
	match (data.u16At(table)) {
		1 => {
			return recordCovering(data, table + 4, count, 2, 0, glyph);
		},
		2 => {
			const found = recordCovering(data, table + 4, count, 6, 2, glyph);
			if (found < 0) { return -1; }
			const record: int64 = table + 4 + 6 * (found as int64);
			return data.u16At(record + 4) + glyph - data.u16At(record);
		},
		_ => {
			return -1;
		},
	};
}

// stbtt__GetGlyphClass: `table` is the offset of a ClassDef table; -1 for an unknown format.
export function getGlyphClass(data: Readonly<Span<uint8>>, table: int64, glyph: int32): int32 {
	match (data.u16At(table)) {
		1 => {
			const startGlyph = data.u16At(table + 2);
			const count = data.u16At(table + 4);
			return glyph >= startGlyph && glyph < startGlyph + count
				? data.u16At(table + 6 + 2 * ((glyph - startGlyph) as int64))
				: 0;
		},
		2 => {
			const found = recordCovering(data, table + 4, data.u16At(table + 2), 6, 2, glyph);
			return found < 0 ? 0 : data.u16At(table + 4 + 6 * (found as int64) + 4);
		},
		_ => {
			return -1;
		},
	};
}
