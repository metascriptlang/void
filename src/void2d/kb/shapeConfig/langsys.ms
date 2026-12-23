import { KbTaggedPointer, kbGetDefaultLangsys, kbGetLangsys, kbGetScript } from "../access";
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

export function chooseLangsys(
	font: KbFont,
	script: uint32,
	language: uint32,
): KbLangsysChoice {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const shapingTables = shapingTableData(m);
	const scriptTag = KB_SCRIPT_TAGS[script] as int64;
	let result: KbLangsysChoice = { langsys: [0, 0], indic3: false };

	for (let shapingTableIndex = 0; shapingTableIndex < 2; shapingTableIndex++) {
		const shapingTable = shapingTables[shapingTableIndex];
		if (shapingTable == 0) {
			continue;
		}

		const scriptList = shapingTable + m.kbU16(shapingTable + 4);
		const scriptCount = m.kbU16(scriptList);
		let chosenLangsys: int64 = 0;
		let latinFallbackTag = FOURCC_LATN;

		for (let scriptIndex = 0; scriptIndex < scriptCount; scriptIndex++) {
			const thisScript: KbTaggedPointer = kbGetScript(
				m,
				scriptList,
				scriptIndex,
			);
			const tag = thisScript.tag;

			const indic3 = tag >> 24 == 0x33;
			const matchMask: int64 = indic3 ? 0xFFFFFF : 0xFFFFFFFF;
			const isDefault = tag == FOURCC_DFLT || tag == FOURCC_DFLT_LOWER;
			const perfectMatch = ((tag ^ scriptTag) & matchMask) == 0;
			if (
				scriptIndex == 0 || perfectMatch || isDefault || tag == latinFallbackTag
			) {
				let langsys = kbGetDefaultLangsys(m, thisScript.at);
				const langsysCount = m.kbU16(thisScript.at + 2);
				for (let langsysIndex = 0; langsysIndex <
				langsysCount; langsysIndex++) {
					const pointer = kbGetLangsys(m, thisScript.at, langsysIndex);
					if (pointer.tag == (language as int64)) {
						langsys = pointer.at;
						break;
					}
				}

				latinFallbackTag = isDefault ? 0 : latinFallbackTag;

				chosenLangsys = langsys;
				if (shapingTableIndex == KB_SHAPING_TABLE_GSUB) {
					result.indic3 = indic3;
				}
				if (perfectMatch) {
					break;
				}
			}
		}
		result.langsys[shapingTableIndex] = chosenLangsys;
	}
	return result;
}
