import {
	KB_BLOB_TABLE_ID_CMAP,
	KB_SIZE_CMAP,
	KB_SIZE_CMAP_0,
	KB_SIZE_CMAP_2,
	KB_SIZE_CMAP_12_13,
	KB_SIZE_CMAP_14,
	KB_SIZE_ENCODING_RECORD,
	kbSwap16,
	kbWrap32,
	kbU8,
	kbU16,
	kbUn16,
	kbS16,
	kbU32,
	kbSetU16,
	kbSwapU16At,
	kbSwapU32At,
	kbSwapArray16,
	kbSwapArray32,
	kbBlobTableOffset,
	kbBlobTableLength,
} from "../blob";
import { KbCmapSubtablePointer, kbGetCmapSubtable } from "../access";
import { KbFont } from "./kbFont";

const KB_CMAP_FORMAT_PRECEDENCE: int32[] = [1, 0, 1, 0, 2, 0, 1, 0, 3, 0, 3, 0, 4, 5];

function isUnicodeSubtable(platformId: int32, encodingId: int32): boolean {
	return platformId == 0 || (platformId == 3 && (encodingId == 1 || encodingId == 10));
}

function selectCmapSubtable(
	m: Span<uint8>,
	cmap: int64,
	tableEnd: int64,
	font: KbFont,
): KbCmapSubtablePointer {
	let result: KbCmapSubtablePointer = { platformId: 0, encodingId: 0, at: 0 };

	const preferredFormat = 1;
	for (let subtableIndex: int64 = 0; subtableIndex < m.kbUn16(cmap + 2); subtableIndex++) {
		const subtable = kbGetCmapSubtable(m, cmap, subtableIndex);
		if (subtable.at + 2 <= tableEnd) {
			let format = m.kbU16(subtable.at);

			if (format > 0xFF && format >> 8 <= 14) {
				format = kbSwap16(format);
				m.kbSetU16(subtable.at, format);
			}

			if (format == 14) {
				if (subtable.at + KB_SIZE_CMAP_14 * 2 <= tableEnd) {
					font.cmap14 = subtable.at;
				}
			} else if (
				format < 14 &&
				isUnicodeSubtable(subtable.platformId, subtable.encodingId)
			) {
				result = subtable;
			} else if (result.at == 0) {
				result = subtable;
			} else if (
				format < 14 && !isUnicodeSubtable(result.platformId, result.encodingId)
			) {
				const precedence = KB_CMAP_FORMAT_PRECEDENCE[format];
				const preferredPrecedence = KB_CMAP_FORMAT_PRECEDENCE[preferredFormat];

				if (
					precedence > preferredPrecedence ||
					(precedence == preferredPrecedence && subtable.platformId == 3)
				) {
					result = subtable;
				}
			}
		}
	}

	return result;
}

export function selectCmapSubtableFromBlob(m: Span<uint8>, font: KbFont): KbCmapSubtablePointer {
	const length = m.kbBlobTableLength(KB_BLOB_TABLE_ID_CMAP);
	if (length < KB_SIZE_CMAP) {
		return { platformId: 0, encodingId: 0, at: 0 };
	}
	const cmap = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_CMAP);
	return selectCmapSubtable(m, cmap, cmap + length, font);
}

function swapCmap0(m: Span<uint8>, subtable: int64, tableEnd: int64): boolean {
	if (subtable + KB_SIZE_CMAP_0 > tableEnd) {
		return false;
	}
	m.kbSwapU16At(subtable + 2);
	m.kbSwapU16At(subtable + 4);
	return true;
}

function swapCmap2(m: Span<uint8>, subtable: int64, tableEnd: int64): boolean {
	if (!m.kbSwapArray16(subtable + 2, 258, tableEnd)) {
		return false;
	}
	let subHeaderCount: int64 = 0;
	for (let highByte: int64 = 0; highByte < 256; highByte++) {
		subHeaderCount = Math.max(subHeaderCount, m.kbUn16(subtable + 6 + highByte * 2) + 1);
	}

	const subHeaders = subtable + KB_SIZE_CMAP_2;
	if (!m.kbSwapArray16(subHeaders, 4 * subHeaderCount, tableEnd)) {
		return false;
	}
	const glyphIds = subHeaders + subHeaderCount * 8;

	let glyphIdCount: int64 = 0;
	for (let headerIndex: int64 = 0; headerIndex < subHeaderCount; headerIndex++) {
		const subHeader = subHeaders + headerIndex * 8;
		const onePastLastGlyphId =
			subHeader + 6 + (m.kbUn16(subHeader + 6) / 2 + m.kbUn16(subHeader + 2)) * 2;
		glyphIdCount = Math.max(glyphIdCount, (onePastLastGlyphId - glyphIds) / 2);
	}
	return m.kbSwapArray16(glyphIds, glyphIdCount, tableEnd);
}

struct KbCmap4 {
	segmentCount: int64;
	endCodes: int64;
	startCodes: int64;
	idDeltas: int64;
	idRangeOffsets: int64;
	glyphIds: int64;
}

function cmap4At(m: Span<uint8>, subtable: int64): KbCmap4 {
	const segmentCount = m.kbUn16(subtable + 6) / 2;
	const endCodes = subtable + 14;
	const startCodes = endCodes + (segmentCount + 1) * 2;
	const idDeltas = startCodes + segmentCount * 2;
	const idRangeOffsets = idDeltas + segmentCount * 2;
	return {
		segmentCount,
		endCodes,
		startCodes,
		idDeltas,
		idRangeOffsets,
		glyphIds: idRangeOffsets + segmentCount * 2,
	};
}

function swapCmap4(m: Span<uint8>, subtable: int64, tableEnd: int64): boolean {
	if (
		!m.kbSwapArray16(subtable + 2, 5, tableEnd) ||
		!m.kbSwapArray16(subtable + 14, m.kbUn16(subtable + 6) * 2 + 1, tableEnd)
	) {
		return false;
	}
	const table = cmap4At(m, subtable);

	let glyphIdCount: int64 = 0;
	for (let segmentIndex: int64 = 0; segmentIndex < table.segmentCount; segmentIndex++) {
		const idRangeOffset = table.idRangeOffsets + segmentIndex * 2;
		const startCode = m.kbUn16(table.startCodes + segmentIndex * 2);
		const endCode = m.kbUn16(table.endCodes + segmentIndex * 2);

		if (startCode == 0xFFFF && endCode == 0xFFFF) {
			m.kbSetU16(idRangeOffset, 0);
		}

		const offset = m.kbUn16(idRangeOffset);
		if (offset != 0) {
			const onePastIdLookup =
				idRangeOffset + (endCode - startCode + 1) * 2 + (offset / 2) * 2;
			glyphIdCount = Math.max(glyphIdCount, (onePastIdLookup - table.glyphIds) / 2);
		}
	}
	return m.kbSwapArray16(table.glyphIds, glyphIdCount, tableEnd);
}

function swapCmap6(m: Span<uint8>, subtable: int64, tableEnd: int64): boolean {
	return (
		m.kbSwapArray16(subtable + 2, 4, tableEnd) &&
		m.kbSwapArray16(subtable + 10, m.kbUn16(subtable + 8), tableEnd)
	);
}

function swapCmap12(m: Span<uint8>, subtable: int64, tableEnd: int64): boolean {
	return (
		m.kbSwapArray32(subtable + 4, 3, tableEnd) &&
		m.kbSwapArray32(
			subtable + KB_SIZE_CMAP_12_13,
			(m.kbU32(subtable + 12) * 3) & 0xFFFFFFFF,
			tableEnd,
		)
	);
}

export function swapCmapSubtable(
	m: Span<uint8>,
	font: KbFont,
	cmap: int64,
	tableEnd: int64,
): boolean {
	m.kbSwapU16At(cmap);
	m.kbSwapU16At(cmap + 2);

	const records = cmap + KB_SIZE_CMAP;
	if (records + m.kbUn16(cmap + 2) * KB_SIZE_ENCODING_RECORD > tableEnd) {
		return false;
	}
	for (let recordIndex: int64 = 0; recordIndex < m.kbUn16(cmap + 2); recordIndex++) {
		const record = records + recordIndex * KB_SIZE_ENCODING_RECORD;
		m.kbSwapU16At(record + 2);
		m.kbSwapU16At(record);
		m.kbSwapU32At(record + 4);
	}

	const subtable = selectCmapSubtable(m, cmap, tableEnd, font).at;
	if (subtable == 0) {
		return false;
	}
	const tableValid = match (m.kbU16(subtable)) {
		0 => swapCmap0(m, subtable, tableEnd),
		2 => swapCmap2(m, subtable, tableEnd),
		4 => swapCmap4(m, subtable, tableEnd),
		6 => swapCmap6(m, subtable, tableEnd),
		12 => swapCmap12(m, subtable, tableEnd),
		_ => false,
	};
	font.cmap = subtable;
	return tableValid;
}

function cmap2GlyphId(m: Span<uint8>, cmap: int64, codepoint: int64): int32 {
	const subHeaders = cmap + KB_SIZE_CMAP_2;
	const high = (codepoint & 0xFF00) == 0 ? codepoint & 0xFF : (codepoint >> 8) & 0xFF;

	const subHeaderIndex = m.kbUn16(cmap + 6 + high * 2) / 8;
	const subHeader = subHeaders + subHeaderIndex * 8;
	const low = subHeaderIndex == 0 ? high : codepoint & 0xFF;

	const offset = (low - m.kbUn16(subHeader)) & 0xFFFFFFFF;
	if (offset >= m.kbUn16(subHeader + 2)) {
		return 0;
	}
	const glyphIds = subHeader + 6 + m.kbUn16(subHeader + 6);
	let glyphId = m.kbUn16(glyphIds + offset * 2);
	if (glyphId != 0) {
		glyphId += m.kbS16(subHeader + 4) as int64;
	}
	return (glyphId & 0xFFFF) as int32;
}

function cmap4GlyphId(m: Span<uint8>, cmap: int64, codepoint: int64): int32 {
	const table = cmap4At(m, cmap);

	let segmentCount = table.segmentCount;
	let segmentIndex: int64 = 0;
	while (segmentCount > 1) {
		const halfCount = segmentCount / 2;
		if (m.kbUn16(table.endCodes + (segmentIndex + halfCount - 1) * 2) < codepoint) {
			segmentIndex += halfCount;
		}
		segmentCount -= halfCount;
	}

	const start = m.kbUn16(table.startCodes + segmentIndex * 2);
	if (codepoint < start || codepoint > m.kbUn16(table.endCodes + segmentIndex * 2)) {
		return 0;
	}
	const delta = m.kbS16(table.idDeltas + segmentIndex * 2) as int64;
	const idRangeOffset = table.idRangeOffsets + segmentIndex * 2;
	const offset = m.kbUn16(idRangeOffset);
	const glyphId =
		offset != 0
			? m.kbUn16(idRangeOffset + (codepoint - start) * 2 + (offset / 2) * 2)
			: codepoint;
	return ((delta + glyphId) & 0xFFFF) as int32;
}

function cmap6GlyphId(m: Span<uint8>, cmap: int64, codepoint: int64): int32 {
	const offset = (codepoint - m.kbUn16(cmap + 6)) & 0xFFFFFFFF;
	return offset < m.kbUn16(cmap + 8) ? m.kbU16(cmap + 10 + offset * 2) : 0;
}

function cmap12GlyphId(m: Span<uint8>, cmap: int64, codepoint: int64): int32 {
	let group = cmap + KB_SIZE_CMAP_12_13;
	let groupCount = m.kbU32(cmap + 12);
	while (groupCount > 1) {
		const halfCount = groupCount / 2;
		if (m.kbU32(group + (halfCount - 1) * 12 + 4) < codepoint) {
			group += halfCount * 12;
		}
		groupCount -= halfCount;
	}

	const start = m.kbU32(group);
	if (codepoint < start || codepoint > m.kbU32(group + 4)) {
		return 0;
	}
	return kbWrap32(m.kbU32(group + 8) + codepoint - start) as int32;
}

export function kbCodepointToGlyphId(font: KbFont, signedCodepoint: int32): int32 {
	const cmap = font.cmap;
	if (cmap == 0) {
		return 0;
	}
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const codepoint = (signedCodepoint as int64) & 0xFFFFFFFF;
	return match (m.kbU16(cmap)) {
		0 => codepoint < 256 ? m.kbU8(cmap + 6 + codepoint) : 0,
		2 => cmap2GlyphId(m, cmap, codepoint),
		4 => cmap4GlyphId(m, cmap, codepoint),
		6 => cmap6GlyphId(m, cmap, codepoint),
		12 => cmap12GlyphId(m, cmap, codepoint),
		_ => 0,
	};
}
