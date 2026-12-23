import {
	Buf,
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

const CFF_CHAR_STRINGS: int32 = 17;
const CFF_CHARSTRING_TYPE: int32 = 0x100 | 6;
const CFF_FD_ARRAY: int32 = 0x100 | 36;
const CFF_FD_SELECT: int32 = 0x100 | 37;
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

function emptyFont(data: Readonly<Span<uint8>>, fontstart: int32): FontInfo {
	return {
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
}

when (voidCff) {
	function dictInt(dict: Buf, key: int32, absent: int32): int32 {
		let source = dict;
		let value: int32[] = [absent];
		source.dictGetInts(key, value);
		return value[0];
	}

	struct CffTables {
		cff: Buf;
		charstrings: Buf;
		gsubrs: Buf;
		subrs: Buf;
		fontdicts: Buf;
		fdselect: Buf;
	}

	function readCff(data: Readonly<Span<uint8>>, cffTable: int32): CffTables | null {
		if (cffTable == 0) { return null; }
		const cff: Buf = { data: data, base: cffTable as int64, size: CFF_BUFFER_SIZE, cursor: 0 };
		let b = cff;
		b.skip(2);
		b.seekTo(b.get8() as int64);
		b.readIndex();
		const topdict = indexGet(b.readIndex(), 0);
		b.readIndex();
		const gsubrs = b.readIndex();
		const subrs = getSubrs(b, topdict);

		const charstrings = dictInt(topdict, CFF_CHAR_STRINGS, 0);
		if (dictInt(topdict, CFF_CHARSTRING_TYPE, 2) != 2 || charstrings == 0) { return null; }
		const fdarray = dictInt(topdict, CFF_FD_ARRAY, 0);
		const fdselect = dictInt(topdict, CFF_FD_SELECT, 0);
		if (fdarray != 0 && fdselect == 0) { return null; }
		let tables: CffTables = {
			cff,
			charstrings: newBuf(data),
			gsubrs,
			subrs,
			fontdicts: newBuf(data),
			fdselect: newBuf(data),
		};
		if (fdarray != 0) {
			b.seekTo(fdarray as int64);
			tables.fontdicts = b.readIndex();
			const rest = asInt32((b.size as int64) - (fdselect as int64));
			tables.fdselect = b.range(fdselect, rest);
		}
		b.seekTo(charstrings as int64);
		tables.charstrings = b.readIndex();
		return tables;
	}
}

function unicodeIndexMap(data: Readonly<Span<uint8>>, cmap: int64): int32 {
	let indexMap: int32 = 0;
	const tables = data.u16At(cmap + 2);
	for (let i: int32 = 0; i < tables; i++) {
		const record: int64 = cmap + 4 + 8 * (i as int64);
		const platform = data.u16At(record);
		const encoding = data.u16At(record + 2);
		if (
			platform == PLATFORM_ID_UNICODE ||
			(platform == PLATFORM_ID_MICROSOFT &&
				(encoding == MS_EID_UNICODE_BMP || encoding == MS_EID_UNICODE_FULL))
		) {
			indexMap = asInt32(cmap + data.u32At(record + 4));
		}
	}
	return indexMap;
}

// stbtt_InitFont: null where stb returns 0.
export function initFont(data: Readonly<Span<uint8>>, fontstart: int32): FontInfo | null {
	let info = emptyFont(data, fontstart);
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
			const tables = readCff(data, findTable(data, fontstart, "CFF "));
			if (tables == null) { return null; }
			info.cff = tables.cff;
			info.charstrings = tables.charstrings;
			info.gsubrs = tables.gsubrs;
			info.subrs = tables.subrs;
			info.fontdicts = tables.fontdicts;
			info.fdselect = tables.fdselect;
		} else {
			return null;
		}
	}

	const maxp = findTable(data, fontstart, "maxp");
	info.numGlyphs = maxp != 0 ? data.u16At((maxp as int64) + 4) : 0xFFFF;
	info.svg = -1;
	info.indexMap = unicodeIndexMap(data, cmap as int64);
	if (info.indexMap == 0) { return null; }
	info.indexToLocFormat = data.u16At((info.head as int64) + 50);
	return info;
}
