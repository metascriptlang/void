import {
	KB_BLOB_HEADER_GLYPH_COUNT,
	KB_BLOB_TABLE_ID_CMAP,
	KB_BLOB_TABLE_ID_GDEF,
	KB_BLOB_TABLE_ID_GPOS,
	KB_BLOB_TABLE_ID_GSUB,
	KB_BLOB_TABLE_ID_HEAD,
	KB_BLOB_TABLE_ID_HHEA,
	KB_BLOB_TABLE_ID_HMTX,
	KB_BLOB_TABLE_ID_MAXP,
	KB_BLOB_TABLE_ID_NAME,
	KB_BLOB_TABLE_ID_OS2,
	KB_BLOB_TABLE_ID_VHEA,
	KB_BLOB_TABLE_ID_VMTX,
	KB_SIZE_CMAP,
	KB_SIZE_GDEF,
	KB_SIZE_HEA,
	KB_SIZE_HEAD,
	KB_SIZE_NAME,
	kbU16,
	kbUn16,
	kbU32,
	kbSetU32,
	kbSwapU16At,
	kbSwapU32At,
	kbSwapArray16Unchecked,
	kbSwapArray32Unchecked,
	kbSwapArray16,
	kbBlobTableOffset,
	kbBlobTableLength,
	kbBlobTableData,
} from "../blob";
import { kbGetLookup, kbGetLookupList, kbUnpackLookup } from "../access";
import {
	KbSwapContext,
	kbSwapArray16Context,
	kbSwapArray32Context,
	kbSwapClassDefinition,
	kbSwapCoverage,
	kbSwapGposLookupSubtable,
	kbSwapGsubGposCommon,
	kbSwapGsubLookupSubtable,
	kbSwapItemVariationStore,
	kbSwapLookup,
} from "../swap";
import { KbFont } from "./kbFont";
import { swapCmapSubtable } from "./cmap";

struct KbTableHeader {
	at: int64;
	end: int64;
	tooShort: boolean;
}

export function blobTableHeaderChecked(
	m: Span<uint8>,
	tableId: int32,
	headerSize: int64,
): KbTableHeader {
	const length = m.kbBlobTableLength(tableId);
	if (length == 0 || length < headerSize) {
		return { at: 0, end: 0, tooShort: length != 0 };
	}
	const at = m.kbBlobTableOffset(tableId);
	return { at, end: at + length, tooShort: false };
}

function swapHead(m: Span<uint8>): boolean {
	const head = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_HEAD, KB_SIZE_HEAD);
	if (head.at != 0) {
		m.kbSwapArray16Unchecked(head.at, 2);
		m.kbSwapArray32Unchecked(head.at + 4, 2);
		m.kbSwapArray16Unchecked(head.at + 16, 2);
		m.kbSwapArray16Unchecked(head.at + 36, 9);
	}
	return !head.tooShort;
}

function swapCmap(m: Span<uint8>, font: KbFont): boolean {
	const cmap = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_CMAP, KB_SIZE_CMAP);
	if (cmap.at != 0) {
		return swapCmapSubtable(m, font, cmap.at, cmap.end);
	}
	return !cmap.tooShort;
}

function swapGdef(m: Span<uint8>): boolean {
	const length = m.kbBlobTableLength(KB_BLOB_TABLE_ID_GDEF);
	if (length == 0) {
		return true;
	}
	const gdef = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_GDEF);
	if (!m.kbSwapArray16(gdef, 6, gdef + length)) {
		return false;
	}

	const minorVersion = m.kbUn16(gdef + 2);
	if (minorVersion < 2) {
		return true;
	}
	if (length < 14) {
		return false;
	}
	m.kbSwapU16At(gdef + 12);

	if (minorVersion != 3) {
		return true;
	}
	if (length < KB_SIZE_GDEF) {
		return false;
	}
	m.kbSwapU32At(gdef + 14);
	return true;
}

function swapHea(m: Span<uint8>, tableId: int32): boolean {
	const length = m.kbBlobTableLength(tableId);
	if (length == 0) {
		return true;
	}
	const hea = m.kbBlobTableOffset(tableId);
	return m.kbSwapArray16(hea, KB_SIZE_HEA / 2, hea + length);
}

function swapMtx(m: Span<uint8>, tableId: int32): void {
	const length = m.kbBlobTableLength(tableId);
	if (length != 0) {
		m.kbSwapArray16Unchecked(m.kbBlobTableOffset(tableId), length / 2);
	}
}

function swapMaxp(m: Span<uint8>): boolean {
	const length = m.kbBlobTableLength(KB_BLOB_TABLE_ID_MAXP);
	if (length == 0) {
		return true;
	}
	if (length < 6) {
		return false;
	}
	const maxp = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_MAXP);
	m.kbSwapU16At(maxp);
	m.kbSwapU16At(maxp + 2);

	const majorVersion = m.kbUn16(maxp);
	const minorVersion = m.kbUn16(maxp + 2);
	let u16Count: int64 = 0;
	if (majorVersion == 0 && minorVersion == 0x5000) {
		u16Count = 1;
	} else if (majorVersion == 1 && minorVersion == 0) {
		u16Count = 14;
	}

	if (!m.kbSwapArray16(maxp + 4, u16Count, maxp + length)) {
		return false;
	}
	m.kbSetU32(KB_BLOB_HEADER_GLYPH_COUNT, m.kbU16(maxp + 4));
	return true;
}

function swapOs2(m: Span<uint8>): boolean {
	const length = m.kbBlobTableLength(KB_BLOB_TABLE_ID_OS2);
	if (length == 0) {
		return true;
	}
	if (length < 68) {
		return false;
	}
	const os2 = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_OS2);
	m.kbSwapArray16Unchecked(os2, 16);
	m.kbSwapArray32Unchecked(os2 + 42, 4);
	m.kbSwapArray16Unchecked(os2 + 62, 3);
	if (length < 78) {
		return true;
	}
	m.kbSwapArray16Unchecked(os2 + 68, 5);

	const version = m.kbUn16(os2);
	if (version < 1) {
		return true;
	}
	if (length < 86) {
		return false;
	}
	m.kbSwapArray32Unchecked(os2 + 78, 2);
	if (version < 2) {
		return true;
	}
	if (length < 96) {
		return false;
	}
	m.kbSwapArray16Unchecked(os2 + 86, 5);
	if (version < 5) {
		return true;
	}
	if (length < 100) {
		return false;
	}
	m.kbSwapArray16Unchecked(os2 + 96, 2);
	return true;
}

function swapName(m: Span<uint8>): boolean {
	const name = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_NAME, KB_SIZE_NAME);
	if (name.at == 0) {
		return !name.tooShort;
	}
	m.kbSwapArray16Unchecked(name.at, 3);
	return m.kbSwapArray16(name.at + KB_SIZE_NAME, m.kbUn16(name.at + 2) * 6, name.end);
}

// Every table is swapped even after one was found invalid, as the C does.
export function swapHeadAndTables(m: Span<uint8>, font: KbFont): boolean {
	let valid = swapHead(m);
	font.hasBlob = true;
	valid = swapCmap(m, font) && valid;
	valid = swapGdef(m) && valid;
	valid = swapHea(m, KB_BLOB_TABLE_ID_HHEA) && valid;
	valid = swapHea(m, KB_BLOB_TABLE_ID_VHEA) && valid;
	swapMtx(m, KB_BLOB_TABLE_ID_HMTX);
	swapMtx(m, KB_BLOB_TABLE_ID_VMTX);
	valid = swapMaxp(m) && valid;
	valid = swapOs2(m) && valid;
	return swapName(m) && valid;
}

function swapMarkGlyphSets(m: Span<uint8>, c: KbSwapContext, markGlyphSets: int64): void {
	kbSwapArray16Context(m, c, markGlyphSets, 2);
	if (m.kbU16(markGlyphSets) != 1) {
		return;
	}
	const coverageOffsets = markGlyphSets + 4;
	kbSwapArray32Context(m, c, coverageOffsets, m.kbUn16(markGlyphSets + 2));

	for (let setIndex: int64 = 0; setIndex < m.kbUn16(markGlyphSets + 2); setIndex++) {
		kbSwapCoverage(m, c, markGlyphSets + m.kbU32(coverageOffsets + setIndex * 4));
	}
}

export function swapGdefDefinitions(m: Span<uint8>, c: KbSwapContext): void {
	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);
	if (gdef == 0) {
		return;
	}
	if (m.kbUn16(gdef + 4) != 0) {
		kbSwapClassDefinition(m, c, gdef + m.kbUn16(gdef + 4));
	}
	if (m.kbUn16(gdef + 10) != 0) {
		kbSwapClassDefinition(m, c, gdef + m.kbUn16(gdef + 10));
	}
	if (m.kbUn16(gdef + 2) >= 2 && m.kbUn16(gdef + 12) != 0) {
		swapMarkGlyphSets(m, c, gdef + m.kbUn16(gdef + 12));
	}
	if (m.kbUn16(gdef + 2) >= 3 && m.kbU32(gdef + 14) != 0) {
		kbSwapItemVariationStore(m, c, gdef + m.kbU32(gdef + 14));
	}
}

function swapLookupList(m: Span<uint8>, c: KbSwapContext, tableId: int32): void {
	const gsubGpos = m.kbBlobTableData(tableId);
	if (gsubGpos == 0) {
		return;
	}
	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);
	const inGpos = tableId == KB_BLOB_TABLE_ID_GPOS;

	kbSwapGsubGposCommon(m, c, gsubGpos);

	const lookupList = kbGetLookupList(m, gsubGpos);
	m.kbSwapU16At(lookupList);
	kbSwapArray16Context(m, c, lookupList + 2, m.kbUn16(lookupList));

	for (let lookupIndex: int64 = 0; lookupIndex < m.kbUn16(lookupList); lookupIndex++) {
		const packedLookup = kbGetLookup(m, lookupList, lookupIndex);
		if (!kbSwapLookup(m, c, packedLookup)) {
			continue;
		}
		const lookup = kbUnpackLookup(m, gdef, packedLookup);
		const subtableCount = lookup.subtableCount as int64;
		for (let subtableIndex: int64 = 0; subtableIndex < subtableCount; subtableIndex++) {
			const base = packedLookup + m.kbUn16(lookup.subtableOffsets + subtableIndex * 2);
			if (inGpos) {
				kbSwapGposLookupSubtable(m, c, lookup.type, base);
			} else {
				kbSwapGsubLookupSubtable(m, c, lookup.type, base);
			}
		}
	}
}

export function swapLookupLists(m: Span<uint8>, c: KbSwapContext): void {
	swapLookupList(m, c, KB_BLOB_TABLE_ID_GSUB);
	swapLookupList(m, c, KB_BLOB_TABLE_ID_GPOS);
}
