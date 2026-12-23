import { FontInfo, asInt32, i16At, i32At, u16At, u32At, u8At } from "./fontInfo";

const LOW_32: int64 = 0xFFFFFFFF;

function byteEncoded(data: Readonly<Span<uint8>>, map: int64, codepoint: int32): int32 {
	const bytes = data.u16At(map + 2);
	return codepoint < bytes - 6 ? data.u8At(map + 6 + (codepoint as int64)) : 0;
}

function trimmedTable(data: Readonly<Span<uint8>>, map: int64, codepoint: int64): int32 {
	const first = data.u16At(map + 6) as int64;
	const count = data.u16At(map + 8) as int64;
	return codepoint >= first && codepoint < first + count
		? data.u16At(map + 10 + (codepoint - first) * 2)
		: 0;
}

function segmentOf(data: Readonly<Span<uint8>>, map: int64, codepoint: int32): int64 {
	let searchRange = (data.u16At(map + 8) >> 1) as int64;
	let entrySelector = data.u16At(map + 10);
	const rangeShift = (data.u16At(map + 12) >> 1) as int64;
	const endCount: int64 = map + 14;
	let search: int64 = endCount;
	if (codepoint >= data.u16At(search + rangeShift * 2)) { search += rangeShift * 2; }
	search -= 2;
	while (entrySelector != 0) {
		searchRange >>= 1;
		if (codepoint > data.u16At(search + searchRange * 2)) { search += searchRange * 2; }
		entrySelector -= 1;
	}
	search += 2;
	return ((search - endCount) >> 1) & 0xFFFF;
}

function segmentMapped(data: Readonly<Span<uint8>>, map: int64, codepoint: int32): int32 {
	if (codepoint > 0xFFFF) { return 0; }
	const segments = ((data.u16At(map + 6) >> 1) as int64) * 2;
	const entry = segmentOf(data, map, codepoint) * 2;
	const lastAt: int64 = map + 14 + entry;
	const startAt: int64 = lastAt + segments + 2;
	const deltaAt: int64 = startAt + segments;
	const offsetAt: int64 = deltaAt + segments;

	const start = data.u16At(startAt);
	if (codepoint < start || codepoint > data.u16At(lastAt)) { return 0; }
	const offset = data.u16At(offsetAt) as int64;
	return offset == 0
		? (codepoint + data.i16At(deltaAt)) & 0xFFFF
		: data.u16At(offsetAt + offset + ((codepoint - start) as int64) * 2);
}

function groupMapped(
	data: Readonly<Span<uint8>>,
	map: int64,
	codepoint: int64,
	sequential: boolean,
): int32 {
	let low: int32 = 0;
	let high: int32 = data.i32At(map + 12);
	while (low < high) {
		const mid: int32 = low + ((high - low) >> 1);
		const group: int64 = map + 16 + (mid as int64) * 12;
		const startChar = data.u32At(group);
		if (codepoint < startChar) {
			high = mid;
		} else if (codepoint > data.u32At(group + 4)) {
			low = mid + 1;
		} else {
			const startGlyph = data.u32At(group + 8);
			return asInt32(sequential ? startGlyph + codepoint - startChar : startGlyph);
		}
	}
	return 0;
}

// stbtt_FindGlyphIndex: 0 for an unmapped codepoint or a cmap format stb does not read.
export function findGlyphIndex(info: FontInfo, codepoint: int32): int32 {
	const data = info.data;
	const map: int64 = info.indexMap as int64;
	const unsigned: int64 = (codepoint as int64) & LOW_32;
	return match (data.u16At(map)) {
		0 => byteEncoded(data, map, codepoint),
		4 => segmentMapped(data, map, codepoint),
		6 => trimmedTable(data, map, unsigned),
		12 => groupMapped(data, map, unsigned, true),
		13 => groupMapped(data, map, unsigned, false),
		_ => 0,
	};
}
