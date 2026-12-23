import {
	FontInfo,
	asInt32,
	findTable,
	hasTag,
	i32At,
	newBuf,
	u16At,
	u32At,
	u8At,
} from "./fontInfo";
when (voidCff) {
	import {
		dictGetInts,
		get8,
		getSubrs,
		indexGet,
		range,
		readIndex,
		seekTo,
		skip,
	} from "./cff";
}

const PLATFORM_ID_UNICODE: int32 = 0;
const PLATFORM_ID_MICROSOFT: int32 = 3;
const MS_EID_UNICODE_BMP: int32 = 1;
const MS_EID_UNICODE_FULL: int32 = 10;
const CFF_BUFFER_SIZE: int32 = 512 * 1024 * 1024;

function isFont(data: Readonly<Span<uint8>>): boolean {
	if (data.u8At(0) == 0x31 && data.u8At(1) == 0 && data.u8At(2) == 0 && data.u8At(3) == 0) {
		return true;
	}
	if (data.hasTag(0, "typ1") || data.hasTag(0, "OTTO")) { return true; }
	if (data.u8At(0) == 0 && data.u8At(1) == 1 && data.u8At(2) == 0 && data.u8At(3) == 0) {
		return true;
	}
	return data.hasTag(0, "true");
}

// stbtt_GetFontOffsetForIndex: -1 when `index` is not a face of the file.
export function getFontOffsetForIndex(data: Readonly<Span<uint8>>, index: int32): int32 {
	if (isFont(data)) { return index == 0 ? 0 : -1; }
	if (data.hasTag(0, "ttcf")) {
		const version = data.u32At(4);
		if (version == 0x00010000 || version == 0x00020000) {
			const count = data.i32At(8);
			if (index >= count) { return -1; }
			return asInt32(data.u32At(12 + (index as int64) * 4));
		}
	}
	return -1;
}

// stbtt_InitFont: null where stb returns 0.
export function initFont(data: Readonly<Span<uint8>>, fontstart: int32): FontInfo | null {
	let info: FontInfo = {
		data: data,
		fontstart: fontstart,
		numGlyphs: 0,
		loca: 0,
		head: 0,
		glyf: 0,
		hhea: 0,
		hmtx: 0,
		kern: 0,
		gpos: 0,
		svg: 0,
		indexMap: 0,
		indexToLocFormat: 0,
		cff: newBuf(data),
		charstrings: newBuf(data),
		gsubrs: newBuf(data),
		subrs: newBuf(data),
		fontdicts: newBuf(data),
		fdselect: newBuf(data),
	};
	const cmap = findTable(data, fontstart, "cmap");
	info.loca = findTable(data, fontstart, "loca");
	info.head = findTable(data, fontstart, "head");
	info.glyf = findTable(data, fontstart, "glyf");
	info.hhea = findTable(data, fontstart, "hhea");
	info.hmtx = findTable(data, fontstart, "hmtx");
	info.kern = findTable(data, fontstart, "kern");
	info.gpos = findTable(data, fontstart, "GPOS");
	if (cmap == 0 || info.head == 0 || info.hhea == 0 || info.hmtx == 0) { return null; }
	if (info.glyf != 0) {
		if (info.loca == 0) { return null; }
	} else {
		when (voidCff) {
			const cffTable = findTable(data, fontstart, "CFF ");
			if (cffTable == 0) { return null; }
			info.cff = { data: data, base: cffTable as int64, size: CFF_BUFFER_SIZE, cursor: 0 };
			let b = info.cff;
			b.skip(2);
			b.seekTo(b.get8() as int64);
			b.readIndex();
			let topdictIndex = b.readIndex();
			let topdict = indexGet(topdictIndex, 0);
			b.readIndex();
			info.gsubrs = b.readIndex();
			let charstrings: int32[] = [0];
			let charstringType: int32[] = [2];
			let fdarrayOffset: int32[] = [0];
			let fdselectOffset: int32[] = [0];
			topdict.dictGetInts(17, charstrings);
			topdict.dictGetInts(0x100 | 6, charstringType);
			topdict.dictGetInts(0x100 | 36, fdarrayOffset);
			topdict.dictGetInts(0x100 | 37, fdselectOffset);
			info.subrs = getSubrs(b, topdict);
			if (charstringType[0] != 2) { return null; }
			if (charstrings[0] == 0) { return null; }
			if (fdarrayOffset[0] != 0) {
				if (fdselectOffset[0] == 0) { return null; }
				b.seekTo(fdarrayOffset[0] as int64);
				info.fontdicts = b.readIndex();
				info.fdselect = b.range(
					fdselectOffset[0],
					asInt32((b.size as int64) - (fdselectOffset[0] as int64)),
				);
			}
			b.seekTo(charstrings[0] as int64);
			info.charstrings = b.readIndex();
		} else {
			return null;
		}
	}
	const maxp = findTable(data, fontstart, "maxp");
	info.numGlyphs = maxp != 0 ? data.u16At((maxp as int64) + 4) : 0xFFFF;
	info.svg = -1;
	const tables = data.u16At((cmap as int64) + 2);
	info.indexMap = 0;
	for (let i: int32 = 0; i < tables; i++) {
		const record: int64 = (cmap as int64) + 4 + 8 * (i as int64);
		const platform = data.u16At(record);
		if (platform == PLATFORM_ID_MICROSOFT) {
			const encoding = data.u16At(record + 2);
			if (encoding == MS_EID_UNICODE_BMP || encoding == MS_EID_UNICODE_FULL) {
				info.indexMap = asInt32((cmap as int64) + data.u32At(record + 4));
			}
		} else if (platform == PLATFORM_ID_UNICODE) {
			info.indexMap = asInt32((cmap as int64) + data.u32At(record + 4));
		}
	}
	if (info.indexMap == 0) { return null; }
	info.indexToLocFormat = data.u16At((info.head as int64) + 50);
	return info;
}
