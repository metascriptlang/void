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
	let result: KbTableHeader = { at: 0, end: 0, tooShort: false };
	const length = m.kbBlobTableLength(tableId);
	if (length != 0) {
		if (length >= headerSize) {
			result.at = m.kbBlobTableOffset(tableId);
			result.end = result.at + length;
		} else {
			result.tooShort = true;
		}
	}
	return result;
}

export function swapHeadAndTables(m: Span<uint8>, font: KbFont): boolean {
	let invalid = false;

	const head = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_HEAD, KB_SIZE_HEAD);
	invalid = invalid || head.tooShort;
	if (head.at != 0) {
		m.kbSwapArray16Unchecked(head.at, 2);
		m.kbSwapArray32Unchecked(head.at + 4, 2);
		m.kbSwapArray16Unchecked(head.at + 16, 2);
		m.kbSwapArray16Unchecked(head.at + 36, 9);
	}

	font.hasBlob = true;

	const cmap = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_CMAP, KB_SIZE_CMAP);
	invalid = invalid || cmap.tooShort;
	if (cmap.at != 0) {
		if (!swapCmapSubtable(m, font, cmap.at, cmap.end)) {
			invalid = true;
		}
	}

	const gdefLength = m.kbBlobTableLength(KB_BLOB_TABLE_ID_GDEF);
	if (gdefLength != 0) {
		const gdef = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_GDEF);
		const tableEnd = gdef + gdefLength;

		if (m.kbSwapArray16(gdef, 6, tableEnd)) {
			if (m.kbUn16(gdef + 2) >= 2) {
				if (gdefLength >= 14) {
					m.kbSwapU16At(gdef + 12);

					if (m.kbUn16(gdef + 2) == 3) {
						if (gdefLength >= KB_SIZE_GDEF) {
							m.kbSwapU32At(gdef + 14);
						} else {
							invalid = true;
						}
					}
				} else {
					invalid = true;
				}
			}
		} else {
			invalid = true;
		}
	}

	const heaTableIds: int32[] = [KB_BLOB_TABLE_ID_HHEA, KB_BLOB_TABLE_ID_VHEA];
	for (let heaTableIndex = 0; heaTableIndex < 2; heaTableIndex++) {
		const heaLength = m.kbBlobTableLength(heaTableIds[heaTableIndex]);
		if (heaLength != 0) {
			const hea = m.kbBlobTableOffset(heaTableIds[heaTableIndex]);
			if (!m.kbSwapArray16(hea, KB_SIZE_HEA / 2, hea + heaLength)) {
				invalid = true;
			}
		}
	}

	const mtxTableIds: int32[] = [KB_BLOB_TABLE_ID_HMTX, KB_BLOB_TABLE_ID_VMTX];
	for (let mtxTableIndex = 0; mtxTableIndex < 2; mtxTableIndex++) {
		const mtxLength = m.kbBlobTableLength(mtxTableIds[mtxTableIndex]);
		if (mtxLength != 0) {
			m.kbSwapArray16Unchecked(
				m.kbBlobTableOffset(mtxTableIds[mtxTableIndex]),
				mtxLength / 2,
			);
		}
	}

	const maxpLength = m.kbBlobTableLength(KB_BLOB_TABLE_ID_MAXP);
	if (maxpLength != 0) {
		if (maxpLength >= 6) {
			const maxp = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_MAXP);
			const tableEnd = maxp + maxpLength;

			m.kbSwapU16At(maxp);
			m.kbSwapU16At(maxp + 2);

			let u16Count: int64 = 0;
			if (m.kbUn16(maxp) == 0 && m.kbUn16(maxp + 2) == 0x5000) {
				u16Count = 1;
			} else if (m.kbUn16(maxp) == 1 && m.kbUn16(maxp + 2) == 0) {
				u16Count = 14;
			}

			if (m.kbSwapArray16(maxp + 4, u16Count, tableEnd)) {
				m.kbSetU32(KB_BLOB_HEADER_GLYPH_COUNT, m.kbU16(maxp + 4));
			} else {
				invalid = true;
			}
		} else {
			invalid = true;
		}
	}

	const os2Length = m.kbBlobTableLength(KB_BLOB_TABLE_ID_OS2);
	if (os2Length != 0) {
		const os2 = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_OS2);

		if (os2Length >= 68) {
			m.kbSwapArray16Unchecked(os2, 16);
			m.kbSwapArray32Unchecked(os2 + 42, 4);
			m.kbSwapArray16Unchecked(os2 + 62, 3);

			const version = m.kbUn16(os2);

			if (os2Length >= 78) {
				m.kbSwapArray16Unchecked(os2 + 68, 5);

				if (version >= 1) {
					if (os2Length >= 86) {
						m.kbSwapArray32Unchecked(os2 + 78, 2);

						if (version >= 2) {
							if (os2Length >= 96) {
								m.kbSwapArray16Unchecked(os2 + 86, 5);

								if (version >= 5) {
									if (os2Length >= 100) {
										m.kbSwapArray16Unchecked(os2 + 96, 2);
									} else {
										invalid = true;
									}
								}
							} else {
								invalid = true;
							}
						}
					} else {
						invalid = true;
					}
				}
			}
		} else {
			invalid = true;
		}
	}

	const name = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_NAME, KB_SIZE_NAME);
	invalid = invalid || name.tooShort;
	if (name.at != 0) {
		m.kbSwapArray16Unchecked(name.at, 3);

		const nameRecords = name.at + KB_SIZE_NAME;

		const u16Count = m.kbUn16(name.at + 2) * 6;
		if (!m.kbSwapArray16(nameRecords, u16Count, name.end)) {
			invalid = true;
		}
	}

	return invalid;
}

export function swapGdefDefinitions(m: Span<uint8>, c: KbSwapContext): void {
	if (m.kbBlobTableLength(KB_BLOB_TABLE_ID_GDEF) != 0) {
		const gdef = m.kbBlobTableOffset(KB_BLOB_TABLE_ID_GDEF);

		if (m.kbUn16(gdef + 4) != 0) {
			kbSwapClassDefinition(m, c, gdef + m.kbUn16(gdef + 4));
		}

		if (m.kbUn16(gdef + 10) != 0) {
			kbSwapClassDefinition(m, c, gdef + m.kbUn16(gdef + 10));
		}

		if (m.kbUn16(gdef + 2) >= 2 && m.kbUn16(gdef + 12) != 0) {
			const markGlyphSets = gdef + m.kbUn16(gdef + 12);
			kbSwapArray16Context(m, c, markGlyphSets, 2);
			if (m.kbU16(markGlyphSets) == 1) {
				const coverageOffsets = markGlyphSets + 4;
				kbSwapArray32Context(
					m,
					c,
					coverageOffsets,
					m.kbUn16(markGlyphSets + 2),
				);

				for (let markGlyphSetIndex: int64 = 0; markGlyphSetIndex <
				m.kbUn16(markGlyphSets + 2); markGlyphSetIndex++) {
					const coverageOffset = m.kbU32(
						coverageOffsets + markGlyphSetIndex * 4,
					);
					kbSwapCoverage(m, c, markGlyphSets + coverageOffset);
				}
			}
		}

		if (m.kbUn16(gdef + 2) >= 3 && m.kbU32(gdef + 14) != 0) {
			kbSwapItemVariationStore(m, c, gdef + m.kbU32(gdef + 14));
		}
	}
}

export function swapLookupLists(m: Span<uint8>, c: KbSwapContext): void {
	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);

	const tableIds: int32[] = [KB_BLOB_TABLE_ID_GSUB, KB_BLOB_TABLE_ID_GPOS];
	for (let tableIdIndex = 0; tableIdIndex < 2; tableIdIndex++) {
		const gsubGpos = m.kbBlobTableData(tableIds[tableIdIndex]);
		const inGpos = tableIds[tableIdIndex] == KB_BLOB_TABLE_ID_GPOS;

		if (gsubGpos != 0) {
			kbSwapGsubGposCommon(m, c, gsubGpos);

			const lookupList = kbGetLookupList(m, gsubGpos);
			m.kbSwapU16At(lookupList);
			kbSwapArray16Context(m, c, lookupList + 2, m.kbUn16(lookupList));

			for (let lookupIndex: int64 = 0; lookupIndex <
			m.kbUn16(lookupList); lookupIndex++) {
				const packedLookup = kbGetLookup(m, lookupList, lookupIndex);

				if (kbSwapLookup(m, c, packedLookup)) {
					const lookup = kbUnpackLookup(m, gdef, packedLookup);

					for (let subtableIndex: int64 = 0; subtableIndex <
					(lookup.subtableCount as int64); subtableIndex++) {
						const base =
							packedLookup +
							m.kbUn16(lookup.subtableOffsets + subtableIndex * 2);

						if (inGpos) {
							kbSwapGposLookupSubtable(m, c, lookup.type, base);
						} else {
							kbSwapGsubLookupSubtable(m, c, lookup.type, base);
						}
					}
				}
			}
		}
	}
}
