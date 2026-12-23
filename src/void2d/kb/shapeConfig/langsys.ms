import { kbGetDefaultLangsys, kbGetLangsys, kbGetScript } from "../access";
import { KB_BLOB_TABLE_ID_GPOS, KB_BLOB_TABLE_ID_GSUB, kbBlobTableData, kbU16 } from "../blob";
import { KbFont } from "../font";
import { KB_SCRIPT_TAGS } from "../shapeTables";

const FOURCC_DFLT: int64 = 0x544C4644;
const FOURCC_DFLT_LOWER: int64 = 0x746C6664;
const FOURCC_LATN: int64 = 0x6E74616C;

export const KB_SHAPING_TABLE_GSUB: int32 = 0;
export const KB_SHAPING_TABLE_GPOS: int32 = 1;

struct KbLangsysChoice {
	langsys: int64[];
	indic3: boolean;
}

export function shapingTableData(m: Readonly<Span<uint8>>): int64[] {
	return [
		m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB),
		m.kbBlobTableData(KB_BLOB_TABLE_ID_GPOS),
	];
}

function langsysOf(m: Readonly<Span<uint8>>, script: int64, language: uint32): int64 {
	const langsysCount = m.kbU16(script + 2);
	for (let index = 0; index < langsysCount; index++) {
		const pointer = kbGetLangsys(m, script, index);
		if (pointer.tag == (language as int64)) {
			return pointer.at;
		}
	}
	return kbGetDefaultLangsys(m, script);
}

struct KbTableLangsys {
	langsys: int64;
	indic3: boolean;
}

function chooseInTable(
	m: Readonly<Span<uint8>>,
	shapingTable: int64,
	scriptTag: int64,
	language: uint32,
): KbTableLangsys {
	let chosen: KbTableLangsys = { langsys: 0, indic3: false };
	let latinFallbackTag = FOURCC_LATN;
	const scriptList = shapingTable + m.kbU16(shapingTable + 4);
	const scriptCount = m.kbU16(scriptList);
	for (let scriptIndex = 0; scriptIndex < scriptCount; scriptIndex++) {
		const script = kbGetScript(m, scriptList, scriptIndex);
		const indic3 = script.tag >> 24 == 0x33;
		const matchMask: int64 = indic3 ? 0xFFFFFF : 0xFFFFFFFF;
		const isDefault = script.tag == FOURCC_DFLT || script.tag == FOURCC_DFLT_LOWER;
		const perfectMatch = ((script.tag ^ scriptTag) & matchMask) == 0;
		if (scriptIndex == 0 || perfectMatch || isDefault || script.tag == latinFallbackTag) {
			chosen = { langsys: langsysOf(m, script.at, language), indic3 };
			latinFallbackTag = isDefault ? 0 : latinFallbackTag;
			if (perfectMatch) {
				break;
			}
		}
	}
	return chosen;
}

export function chooseLangsys(
	font: KbFont,
	script: uint32,
	language: uint32,
): KbLangsysChoice {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const shapingTables = shapingTableData(m);
	const scriptTag = KB_SCRIPT_TAGS[script] as int64;
	let result: KbLangsysChoice = { langsys: [0, 0], indic3: false };
	for (let table = 0; table < 2; table++) {
		if (shapingTables[table] != 0) {
			const chosen = chooseInTable(m, shapingTables[table], scriptTag, language);
			result.langsys[table] = chosen.langsys;
			if (table == KB_SHAPING_TABLE_GSUB) {
				result.indic3 = chosen.indic3;
			}
		}
	}
	return result;
}
