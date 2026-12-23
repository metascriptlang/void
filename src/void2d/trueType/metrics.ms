import { FontInfo, i16At, u16At, u32At } from "./fontInfo";

const LOW_32: int64 = 0xFFFFFFFF;

export struct HMetrics {
	advance: int32;
	bearing: int32;
}

export struct VMetrics {
	ascent: int32;
	descent: int32;
	lineGap: int32;
}

export function getGlyphHMetrics(info: FontInfo, glyphIndex: int32): HMetrics {
	const data = info.data;
	const hmtx: int64 = info.hmtx as int64;
	const at: int64 = glyphIndex as int64;
	const longMetrics = data.u16At((info.hhea as int64) + 34);
	if (glyphIndex < longMetrics) {
		return { advance: data.i16At(hmtx + 4 * at), bearing: data.i16At(hmtx + 4 * at + 2) };
	}
	const longs: int64 = longMetrics as int64;
	return {
		advance: data.i16At(hmtx + 4 * (longs - 1)),
		bearing: data.i16At(hmtx + 4 * longs + 2 * (at - longs)),
	};
}

export function getFontVMetrics(info: FontInfo): VMetrics {
	const hhea: int64 = info.hhea as int64;
	return {
		ascent: info.data.i16At(hhea + 4),
		descent: info.data.i16At(hhea + 6),
		lineGap: info.data.i16At(hhea + 8),
	};
}

export function scaleForMappingEmToPixels(info: FontInfo, pixels: float32): float32 {
	return pixels / (unitsPerEm(info) as float32);
}

export function unitsPerEm(info: FontInfo): int32 {
	return info.data.u16At((info.head as int64) + 18);
}

// stbtt__GetGlyphKernInfoAdvance: the first horizontal format-0 `kern` subtable.
export function getGlyphKernInfoAdvance(info: FontInfo, glyph1: int32, glyph2: int32): int32 {
	if (info.kern == 0) { return 0; }
	const data = info.data;
	const table: int64 = info.kern as int64;
	if (data.u16At(table + 2) < 1) { return 0; }
	if (data.u16At(table + 8) != 1) { return 0; }
	let l: int32 = 0;
	let r: int32 = data.u16At(table + 10) - 1;
	const needle: int64 = ((((glyph1 as int64) << 16) | (glyph2 as int64)) & LOW_32);
	while (l <= r) {
		const m: int32 = (l + r) >> 1;
		const straw = data.u32At(table + 18 + (m as int64) * 6);
		if (needle < straw) {
			r = m - 1;
		} else if (needle > straw) {
			l = m + 1;
		} else {
			return data.i16At(table + 22 + (m as int64) * 6);
		}
	}
	return 0;
}
