import { Summary, fits, u8, u16, i16, u32 } from "./summary";

function glyphInFormat4(s: Summary, map: int64, codepoint: int64): int64 {
	const segcount = s.u16(map + 6) >> 1;
	let searchRange = s.u16(map + 8) >> 1;
	let entrySelector = s.u16(map + 10);
	const rangeShift = s.u16(map + 12) >> 1;
	const endCount = map + 14;
	let search = endCount;
	if (!s.fits(map, 16 + segcount * 8)) { return 0; }
	if (codepoint >= s.u16(search + rangeShift * 2)) {
		search += rangeShift * 2;
	}
	search -= 2;
	while (entrySelector != 0) {
		searchRange >>= 1;
		if (codepoint > s.u16(search + searchRange * 2)) {
			search += searchRange * 2;
		}
		entrySelector -= 1;
	}
	search += 2;
	const item = ((search - endCount) >> 1) & 0xffff;
	if (item >= segcount) { return 0; }
	const start = s.u16(map + 14 + segcount * 2 + 2 + 2 * item);
	const last = s.u16(endCount + 2 * item);
	if (codepoint < start || codepoint > last) { return 0; }
	const offset = s.u16(map + 14 + segcount * 6 + 2 + 2 * item);
	if (offset == 0) {
		const delta = s.i16(map + 14 + segcount * 4 + 2 + 2 * item);
		return (codepoint + delta) & 0xffff;
	}
	return s.u16(offset + (codepoint - start) * 2 + map + 14 + segcount * 6 + 2 + 2 * item);
}

function glyphInGroups(s: Summary, map: int64, codepoint: int64, sharedGlyph: boolean): int64 {
	let low: int64 = 0;
	let high = s.u32(map + 12);
	if (!s.fits(map, 16 + high * 12)) { return 0; }
	while (low < high) {
		const mid = low + ((high - low) >> 1);
		const startChar = s.u32(map + 16 + mid * 12);
		const endChar = s.u32(map + 16 + mid * 12 + 4);
		if (codepoint < startChar) {
			high = mid;
		} else if (codepoint > endChar) {
			low = mid + 1;
		} else {
			const startGlyph = s.u32(map + 16 + mid * 12 + 8);
			if (sharedGlyph) { return startGlyph; }
			return (startGlyph + (codepoint - startChar)) & 0xffffffff;
		}
	}
	return 0;
}

export function stbCompatibleGlyph(s: Summary, codepoint: int64): int64 {
	const map = s.index;
	if (map == 0 || codepoint < 0) { return 0; }
	const format = s.u16(map);
	if (format == 0) {
		const bytes = s.u16(map + 2);
		if (codepoint < bytes - 6) { return s.u8(map + 6 + codepoint); }
		return 0;
	}
	if (format == 6) {
		const first = s.u16(map + 6);
		const count = s.u16(map + 8);
		if (!s.fits(map, 10 + count * 2)) { return 0; }
		if (codepoint >= first && codepoint < first + count) {
			return s.u16(map + 10 + (codepoint - first) * 2);
		}
		return 0;
	}
	if (format == 4) { return glyphInFormat4(s, map, codepoint); }
	if (format == 12) { return glyphInGroups(s, map, codepoint, false); }
	if (format == 13) { return glyphInGroups(s, map, codepoint, true); }
	return 0;
}

export function chooseIndex(s: Summary): int64 {
	let chosen: int64 = 0;
	const records = s.u16(2);
	for (let i: int64 = 0; i < records; i++) {
		const record = 4 + 8 * i;
		if (!s.fits(record, 8)) { break; }
		const platform = s.u16(record);
		const encoding = s.u16(record + 2);
		const offset = s.u32(record + 4);
		if (platform == 3 && (encoding == 1 || encoding == 10)) { chosen = offset; }
		if (platform == 0) { chosen = offset; }
	}
	return s.fits(chosen, 2) ? chosen : 0;
}
