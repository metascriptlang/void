import { FontInfo, asInt32, i16At, i32At, u16At, u32At, u8At } from "./fontInfo";

const LOW_32: int64 = 0xFFFFFFFF;

// stbtt_FindGlyphIndex: 0 for an unmapped codepoint or a cmap format stb does not read.
export function findGlyphIndex(info: FontInfo, codepoint: int32): int32 {
	const data = info.data;
	const map: int64 = info.indexMap as int64;
	const unsigned: int64 = (codepoint as int64) & LOW_32;
	const format = data.u16At(map);
	if (format == 0) {
		const bytes = data.u16At(map + 2);
		if (codepoint < bytes - 6) { return data.u8At(map + 6 + (codepoint as int64)); }
		return 0;
	} else if (format == 6) {
		const first = data.u16At(map + 6) as int64;
		const count = data.u16At(map + 8) as int64;
		if (unsigned >= first && unsigned < first + count) {
			return data.u16At(map + 10 + (unsigned - first) * 2);
		}
		return 0;
	} else if (format == 4) {
		const segcount = (data.u16At(map + 6) >> 1) as int64;
		let searchRange = (data.u16At(map + 8) >> 1) as int64;
		let entrySelector = data.u16At(map + 10);
		const rangeShift = (data.u16At(map + 12) >> 1) as int64;
		const endCount: int64 = map + 14;
		let search: int64 = endCount;
		if (codepoint > 0xFFFF) { return 0; }
		if (codepoint >= data.u16At(search + rangeShift * 2)) { search += rangeShift * 2; }
		search -= 2;
		while (entrySelector != 0) {
			searchRange >>= 1;
			const end = data.u16At(search + searchRange * 2);
			if (codepoint > end) { search += searchRange * 2; }
			entrySelector -= 1;
		}
		search += 2;
		const item: int64 = ((search - endCount) >> 1) & 0xFFFF;
		const start = data.u16At(map + 14 + segcount * 2 + 2 + 2 * item);
		const last = data.u16At(endCount + 2 * item);
		if (codepoint < start || codepoint > last) { return 0; }
		const offset = data.u16At(map + 14 + segcount * 6 + 2 + 2 * item) as int64;
		if (offset == 0) {
			return (codepoint + data.i16At(map + 14 + segcount * 4 + 2 + 2 * item)) & 0xFFFF;
		}
		return data.u16At(
			offset + ((codepoint - start) as int64) * 2 + map + 14 + segcount * 6 + 2 + 2 * item,
		);
	} else if (format == 12 || format == 13) {
		let low: int32 = 0;
		let high: int32 = data.i32At(map + 12);
		while (low < high) {
			const mid: int32 = low + ((high - low) >> 1);
			const group: int64 = map + 16 + (mid as int64) * 12;
			const startChar = data.u32At(group);
			const endChar = data.u32At(group + 4);
			if (unsigned < startChar) {
				high = mid;
			} else if (unsigned > endChar) {
				low = mid + 1;
			} else {
				const startGlyph = data.u32At(group + 8);
				if (format == 12) { return asInt32(startGlyph + unsigned - startChar); }
				return asInt32(startGlyph);
			}
		}
		return 0;
	}
	return 0;
}
