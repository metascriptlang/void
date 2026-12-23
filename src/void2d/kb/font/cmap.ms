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

const KB_CMAP_FORMAT_PRECEDENCE: int32[] = [
	1,
	0,
	1,
	0,
	2,
	0,
	1,
	0,
	3,
	0,
	3,
	0,
	4,
	5,
];

function isUnicodeSubtable(platformId: int32, encodingId: int32): boolean {
	return (
		platformId == 0 ||
		(platformId == 3 && (encodingId == 1 || encodingId == 10))
	);
}

function selectCmapSubtable(
	m: Span<uint8>,
	cmap: int64,
	tableEnd: int64,
	font: KbFont,
): KbCmapSubtablePointer {
	let result: KbCmapSubtablePointer = { platformId: 0, encodingId: 0, at: 0 };

	const preferredFormat = 1;
	for (let subtableIndex: int64 = 0; subtableIndex <
	m.kbUn16(cmap + 2); subtableIndex++) {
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

export function selectCmapSubtableFromBlob(
	m: Span<uint8>,
	font: KbFont,
): KbCmapSubtablePointer {
	let result: KbCmapSubtablePointer = { platformId: 0, encodingId: 0, at: 0 };
	if (m.kbBlobTableLength(KB_BLOB_TABLE_ID_CMAP) >= KB_SIZE_CMAP) {
		const tableEnd =
			m.kbBlobTableOffset(KB_BLOB_TABLE_ID_CMAP) +
			m.kbBlobTableLength(KB_BLOB_TABLE_ID_CMAP);
		result = selectCmapSubtable(
			m,
			m.kbBlobTableOffset(KB_BLOB_TABLE_ID_CMAP),
			tableEnd,
			font,
		);
	}
	return result;
}

export function swapCmapSubtable(
	m: Span<uint8>,
	font: KbFont,
	cmap: int64,
	tableEnd: int64,
): boolean {
	let tableValid = false;
	m.kbSwapU16At(cmap);
	m.kbSwapU16At(cmap + 2);

	const records = cmap + KB_SIZE_CMAP;

	if (records + m.kbUn16(cmap + 2) * KB_SIZE_ENCODING_RECORD <= tableEnd) {
		for (let recordIndex: int64 = 0; recordIndex <
		m.kbUn16(cmap + 2); recordIndex++) {
			const record = records + recordIndex * KB_SIZE_ENCODING_RECORD;
			m.kbSwapU16At(record + 2);
			m.kbSwapU16At(record);
			m.kbSwapU32At(record + 4);
		}

		const preferredSubtable = selectCmapSubtable(m, cmap, tableEnd, font);
		if (preferredSubtable.at != 0) {
			const subtable = preferredSubtable.at;
			const subtableFormat = m.kbU16(subtable);
			match (subtableFormat) {
				0 => {
					if (subtable + KB_SIZE_CMAP_0 <= tableEnd) {
						m.kbSwapU16At(subtable + 2);
						m.kbSwapU16At(subtable + 4);
						tableValid = true;
					}
				},
				2 => {
					if (m.kbSwapArray16(subtable + 2, 258, tableEnd)) {
						let subHeaderCount: int64 = 0;
						for (let highByte: int64 = 0; highByte < 256; highByte++) {
							const subHeaderIndex = m.kbUn16(subtable + 6 + highByte * 2);
							if (subHeaderIndex + 1 > subHeaderCount) {
								subHeaderCount = subHeaderIndex + 1;
							}
						}

						const subHeaders = subtable + KB_SIZE_CMAP_2;
						if (m.kbSwapArray16(subHeaders, 4 * subHeaderCount, tableEnd)) {
							const glyphIds = subHeaders + subHeaderCount * 8;

							let glyphIdCount: int64 = 0;
							for (let headerIndex: int64 = 0; headerIndex <
							subHeaderCount; headerIndex++) {
								const subHeader = subHeaders + headerIndex * 8;

								const onePastLastGlyphId =
									subHeader +
									6 +
									(m.kbUn16(subHeader + 6) / 2 + m.kbUn16(subHeader + 2)) * 2;
								const difference = (onePastLastGlyphId - glyphIds) / 2;
								if (difference > glyphIdCount) {
									glyphIdCount = difference;
								}
							}

							if (m.kbSwapArray16(glyphIds, glyphIdCount, tableEnd)) {
								tableValid = true;
							}
						}
					}
				},
				4 => {
					if (
						m.kbSwapArray16(subtable + 2, 5, tableEnd) &&
						m.kbSwapArray16(
							subtable + 14,
							m.kbUn16(subtable + 6) * 2 + 1,
							tableEnd,
						)
					) {
						const segmentCount = m.kbUn16(subtable + 6) / 2;
						const endCodes = subtable + 14;
						const startCodes = endCodes + (segmentCount + 1) * 2;
						const idDeltas = startCodes + segmentCount * 2;
						const idRangeOffsets = idDeltas + segmentCount * 2;
						const glyphIds = idRangeOffsets + segmentCount * 2;

						let glyphIdCount: int64 = 0;

						for (let segmentIndex: int64 = 0; segmentIndex <
						segmentCount; segmentIndex++) {
							let offset = m.kbUn16(idRangeOffsets + segmentIndex * 2);
							const startCode = m.kbUn16(startCodes + segmentIndex * 2);
							const endCode = m.kbUn16(endCodes + segmentIndex * 2);

							if (startCode == 0xFFFF && endCode == 0xFFFF) {
								m.kbSetU16(idRangeOffsets + segmentIndex * 2, 0);
								offset = 0;
							}

							if (offset != 0) {
								const onePastIdLookup =
									idRangeOffsets +
									segmentIndex * 2 +
									(endCode - startCode + 1) * 2 +
									(offset / 2) * 2;
								const difference = (onePastIdLookup - glyphIds) / 2;
								if (difference > glyphIdCount) {
									glyphIdCount = difference;
								}
							}
						}

						if (m.kbSwapArray16(glyphIds, glyphIdCount, tableEnd)) {
							tableValid = true;
						}
					}
				},
				6 => {
					if (
						m.kbSwapArray16(subtable + 2, 4, tableEnd) &&
						m.kbSwapArray16(subtable + 10, m.kbUn16(subtable + 8), tableEnd)
					) {
						tableValid = true;
					}
				},
				12 => {
					if (
						m.kbSwapArray32(subtable + 4, 3, tableEnd) &&
						m.kbSwapArray32(
							subtable + KB_SIZE_CMAP_12_13,
							(m.kbU32(subtable + 12) * 3) & 0xFFFFFFFF,
							tableEnd,
						)
					) {
						tableValid = true;
					}
				},
				_ => {
				},
			};

			font.cmap = subtable;
		}
	}

	return tableValid;
}

export function kbCodepointToGlyphId(
	font: KbFont,
	signedCodepoint: int32,
): int32 {
	let result: int32 = 0;
	let codepoint: int64 = (signedCodepoint as int64) & 0xFFFFFFFF;

	const cmapBase = font.cmap;
	if (cmapBase != 0) {
		const m: Span<uint8> = font.blob[0 .. font.blob.length];
		const cmapFormat = m.kbU16(cmapBase);
		match (cmapFormat) {
			0 => {
				if (codepoint < 256) {
					result = m.kbU8(cmapBase + 6 + codepoint);
				}
			},
			2 => {
				const subHeaders = cmapBase + KB_SIZE_CMAP_2;

				let high = (codepoint >> 8) & 0xFF;

				if ((codepoint & 0xFF00) == 0) {
					high = codepoint & 0xFF;
				}

				const subHeaderIndex = m.kbUn16(cmapBase + 6 + high * 2) / 8;
				const subHeader = subHeaders + subHeaderIndex * 8;

				if (subHeaderIndex == 0) {
					codepoint = high;
				} else {
					codepoint = codepoint & 0xFF;
				}

				const offset = (codepoint - m.kbUn16(subHeader)) & 0xFFFFFFFF;
				if (offset < m.kbUn16(subHeader + 2)) {
					const glyphIds = subHeader + 6 + m.kbUn16(subHeader + 6);
					let glyphId = m.kbUn16(glyphIds + offset * 2);

					if (glyphId != 0) {
						glyphId += m.kbS16(subHeader + 4) as int64;
					}

					result = (glyphId & 0xFFFF) as int32;
				}
			},
			4 => {
				let segmentCount = m.kbUn16(cmapBase + 6) / 2;
				const endCodes = cmapBase + 14;
				const startCodes = endCodes + (segmentCount + 1) * 2;
				const idDeltas = startCodes + segmentCount * 2;
				const idRangeOffsets = idDeltas + segmentCount * 2;
				let segmentIndexOffset: int64 = 0;

				if (segmentCount != 0) {
					while (segmentCount > 1) {
						const halfCount = segmentCount / 2;
						segmentIndexOffset =
							m.kbUn16(endCodes + (segmentIndexOffset + halfCount - 1) * 2) <
							codepoint
								? segmentIndexOffset + halfCount
								: segmentIndexOffset;
						segmentCount -= halfCount;
					}
				}

				const start = m.kbUn16(startCodes + segmentIndexOffset * 2);
				if (
					codepoint >= start &&
					codepoint <= m.kbUn16(endCodes + segmentIndexOffset * 2)
				) {
					const delta = m.kbS16(idDeltas + segmentIndexOffset * 2) as int64;
					const rangeOffset = m.kbUn16(idRangeOffsets + segmentIndexOffset * 2);

					let glyphId = delta & 0xFFFF;
					if (rangeOffset != 0) {
						glyphId =
							(glyphId +
								m.kbUn16(
									idRangeOffsets +
										segmentIndexOffset * 2 +
										(codepoint - start) * 2 +
										(rangeOffset / 2) * 2,
								)) &
							0xFFFF;
					} else {
						glyphId = (glyphId + (codepoint & 0xFFFF)) & 0xFFFF;
					}
					result = glyphId as int32;
				}
			},
			6 => {
				const glyphIds = cmapBase + 10;

				const offset = (codepoint - m.kbUn16(cmapBase + 6)) & 0xFFFFFFFF;
				if (offset < m.kbUn16(cmapBase + 8)) {
					result = m.kbU16(glyphIds + offset * 2);
				}
			},
			12 => {
				let groups = cmapBase + KB_SIZE_CMAP_12_13;

				let glyphId: int64 = 0;
				let groupCount = m.kbU32(cmapBase + 12);
				if (groupCount != 0) {
					while (groupCount > 1) {
						const halfCount = groupCount / 2;
						groups =
							m.kbU32(groups + (halfCount - 1) * 12 + 4) < codepoint
								? groups + halfCount * 12
								: groups;
						groupCount -= halfCount;
					}
				}

				if (codepoint >= m.kbU32(groups) && codepoint <= m.kbU32(groups + 4)) {
					const offset = codepoint - m.kbU32(groups);
					glyphId = m.kbU32(groups + 8) + offset;
				}

				result = kbWrap32(glyphId) as int32;
			},
			_ => {
			},
		};
	}

	return result;
}
