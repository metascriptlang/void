import {
	KB_BLOB_HEADER_SIZE,
	KB_BLOB_HEADER_VERSION,
	KB_BLOB_TABLE_ID_AVAR,
	KB_BLOB_TABLE_ID_CMAP,
	KB_BLOB_TABLE_ID_COUNT,
	KB_BLOB_TABLE_ID_FVAR,
	KB_BLOB_TABLE_ID_GDEF,
	KB_BLOB_TABLE_ID_GPOS,
	KB_BLOB_TABLE_ID_GSUB,
	KB_BLOB_TABLE_ID_HEAD,
	KB_BLOB_TABLE_ID_HHEA,
	KB_BLOB_TABLE_ID_HMTX,
	KB_BLOB_TABLE_ID_HVAR,
	KB_BLOB_TABLE_ID_MAXP,
	KB_BLOB_TABLE_ID_MVAR,
	KB_BLOB_TABLE_ID_NAME,
	KB_BLOB_TABLE_ID_OS2,
	KB_BLOB_TABLE_ID_VHEA,
	KB_BLOB_TABLE_ID_VMTX,
	KB_BLOB_TABLE_ID_VVAR,
	KB_BLOB_VERSION_CURRENT,
	KB_FOURCC_KBTS,
	KB_FOURCC_OTTO,
	KB_FOURCC_TTCF,
	KB_FOURCC_V1,
	KB_LOAD_FONT_ERROR_INVALID_FONT,
	KB_LOAD_FONT_ERROR_NEED_TO_CREATE_BLOB,
	KB_LOAD_FONT_ERROR_NONE,
	KB_LOAD_FONT_ERROR_OUT_OF_BOUNDS,
	KbFontBoundsError,
	kbAlign,
	kbBoundsFail,
	kbGlyphLookupMatrixIndex,
	kbU32,
	kbFileU16,
	kbFileU32,
} from "../blob";
import { KbFont } from "./kbFont";
import { selectCmapSubtableFromBlob } from "./cmap";

const KB_BLOB_SIZE_LIMIT: int64 = 256 * 1024 * 1024;

const KB_TAG_HEAD: int64 = 0x64616568;
const KB_TAG_CMAP: int64 = 0x70616D63;
const KB_TAG_GDEF: int64 = 0x46454447;
const KB_TAG_GSUB: int64 = 0x42555347;
const KB_TAG_GPOS: int64 = 0x534F5047;
const KB_TAG_HHEA: int64 = 0x61656868;
const KB_TAG_VHEA: int64 = 0x61656876;
const KB_TAG_HMTX: int64 = 0x78746D68;
const KB_TAG_VMTX: int64 = 0x78746D76;
const KB_TAG_MAXP: int64 = 0x7078616D;
const KB_TAG_OS2: int64 = 0x322F534F;
const KB_TAG_NAME: int64 = 0x656D616E;
const KB_TAG_FVAR: int64 = 0x72617666;
const KB_TAG_AVAR: int64 = 0x72617661;
const KB_TAG_MVAR: int64 = 0x5241564D;
const KB_TAG_HVAR: int64 = 0x52415648;
const KB_TAG_VVAR: int64 = 0x52415656;

export class KbLoadFontState {
	tableOffsets: int64[] = [];
	tableLengths: int64[] = [];
	lookupCount: int64 = 0;
	lookupSubtableCount: int64 = 0;
	glyphCount: int64 = 0;
	scratchSize: int64 = 0;
	glyphLookupMatrixSizeInBytes: int64 = 0;
	glyphLookupSubtableMatrixSizeInBytes: int64 = 0;
	totalSize: int64 = 0;
}

export function kbNewLoadFontState(): KbLoadFontState {
	const state = new KbLoadFontState();
	state.tableOffsets = new Array<int64>(KB_BLOB_TABLE_ID_COUNT);
	state.tableLengths = new Array<int64>(KB_BLOB_TABLE_ID_COUNT);
	return state;
}

function fileU16(data: Readonly<Span<uint8>>, at: int64): int64 {
	return data.kbFileU16(at) as int64;
}

function tagToTableId(tag: int64): int32 {
	match (tag) {
		KB_TAG_HEAD => {
			return KB_BLOB_TABLE_ID_HEAD;
		},
		KB_TAG_CMAP => {
			return KB_BLOB_TABLE_ID_CMAP;
		},
		KB_TAG_GDEF => {
			return KB_BLOB_TABLE_ID_GDEF;
		},
		KB_TAG_GSUB => {
			return KB_BLOB_TABLE_ID_GSUB;
		},
		KB_TAG_GPOS => {
			return KB_BLOB_TABLE_ID_GPOS;
		},
		KB_TAG_HHEA => {
			return KB_BLOB_TABLE_ID_HHEA;
		},
		KB_TAG_VHEA => {
			return KB_BLOB_TABLE_ID_VHEA;
		},
		KB_TAG_HMTX => {
			return KB_BLOB_TABLE_ID_HMTX;
		},
		KB_TAG_VMTX => {
			return KB_BLOB_TABLE_ID_VMTX;
		},
		KB_TAG_MAXP => {
			return KB_BLOB_TABLE_ID_MAXP;
		},
		KB_TAG_OS2 => {
			return KB_BLOB_TABLE_ID_OS2;
		},
		KB_TAG_NAME => {
			return KB_BLOB_TABLE_ID_NAME;
		},
		KB_TAG_FVAR => {
			return KB_BLOB_TABLE_ID_FVAR;
		},
		KB_TAG_AVAR => {
			return KB_BLOB_TABLE_ID_AVAR;
		},
		KB_TAG_MVAR => {
			return KB_BLOB_TABLE_ID_MVAR;
		},
		KB_TAG_HVAR => {
			return KB_BLOB_TABLE_ID_HVAR;
		},
		KB_TAG_VVAR => {
			return KB_BLOB_TABLE_ID_VVAR;
		},
		_ => {
			return 0;
		},
	};
}

function matrixSizeInWords(rowCount: int64, glyphCount: int64): int64 {
	if (rowCount == 0 || glyphCount == 0) {
		return 0;
	}
	return (
		kbGlyphLookupMatrixIndex(rowCount - 1, glyphCount - 1, glyphCount).word + 1
	);
}

function loadFontUnchecked(
	font: KbFont,
	state: KbLoadFontState,
	data: Readonly<Span<uint8>>,
	fontIndex: int32,
): int32 {
	let result = KB_LOAD_FONT_ERROR_NONE;
	const size = data.length as int64;

	if (size >= 4) {
		const fileEnd = size;
		let magic = data.kbU32(0);
		let directoryOffset: int64 = 0;

		if (magic == KB_FOURCC_TTCF) {
			magic = 0;

			if (size >= 12) {
				const fontCount = data.kbFileU32(8);

				if (
					((fontIndex as int64) & 0xFFFFFFFF) < fontCount &&
					size >= 12 + 4 * fontCount
				) {
					directoryOffset = data.kbFileU32(12 + (fontIndex as int64) * 4);
					magic = KB_FOURCC_V1;
				}
			}
		}

		match (magic) {
			KB_FOURCC_OTTO | KB_FOURCC_V1 => {
				result = KB_LOAD_FONT_ERROR_NEED_TO_CREATE_BLOB;

				const directoryTableCount = fileU16(data, directoryOffset + 4);
				const tables = directoryOffset + 12;

				const directoryTableCapacity: int64 =
					fileEnd - tables >= 0 ? (fileEnd - tables) / 16 : 0x7FFFFFFFFFFFFFFF;
				if (directoryTableCount <= directoryTableCapacity) {
					for (let tableIndex: int64 = 0; tableIndex <
					directoryTableCount; tableIndex++) {
						const table = tables + tableIndex * 16;
						const tableOffset = data.kbFileU32(table + 8);
						const tableLength = data.kbFileU32(table + 12);

						const tableEnd = tableOffset + tableLength;
						if (
							tableOffset >= tables + directoryTableCount * 16 &&
							tableEnd <= fileEnd
						) {
							const tableId = tagToTableId(data.kbU32(table));

							if (tableId != 0) {
								state.tableOffsets[tableId] = tableOffset;
								state.tableLengths[tableId] = tableLength;
							}
						}
					}
				}

				{
					let totalLookupCount: int64 = 0;
					let totalSubtableCount: int64 = 0;

					const gsubGposTableIds: int32[] = [
						KB_BLOB_TABLE_ID_GSUB,
						KB_BLOB_TABLE_ID_GPOS,
					];
					for (let gsubGposTableIndex = 0; gsubGposTableIndex <
					2; gsubGposTableIndex++) {
						const tableId = gsubGposTableIds[gsubGposTableIndex];
						const length = state.tableLengths[tableId];

						if (length != 0) {
							const gsubGpos = state.tableOffsets[tableId];
							const scriptListOffset = fileU16(data, gsubGpos + 4);
							const featureListOffset = fileU16(data, gsubGpos + 6);
							const lookupListOffset = fileU16(data, gsubGpos + 8);

							if (
								scriptListOffset == 0 &&
								featureListOffset == 0 &&
								lookupListOffset == 0
							) {
								state.tableOffsets[tableId] = 0;
								state.tableLengths[tableId] = 0;
							} else if (
								scriptListOffset + 2 > length ||
								featureListOffset + 2 > length ||
								lookupListOffset + 2 > length
							) {
								return KB_LOAD_FONT_ERROR_INVALID_FONT;
							} else {
								const lookupList = gsubGpos + fileU16(data, gsubGpos + 8);
								const lookupOffsets = lookupList + 2;
								const lookupCount = fileU16(data, lookupList);

								for (let lookupIndex: int64 = 0; lookupIndex <
								lookupCount; lookupIndex++) {
									const lookup =
										lookupList + fileU16(data, lookupOffsets + lookupIndex * 2);
									totalSubtableCount += fileU16(data, lookup + 4);
								}

								totalLookupCount += lookupCount;
							}
						}
					}

					state.lookupCount = totalLookupCount & 0xFFFFFFFF;
					state.lookupSubtableCount = totalSubtableCount & 0xFFFFFFFF;
				}

				{
					let glyphCount: int64 = 0;

					if (state.tableLengths[KB_BLOB_TABLE_ID_MAXP] != 0) {
						glyphCount = fileU16(
							data,
							state.tableOffsets[KB_BLOB_TABLE_ID_MAXP] + 4,
						);
					}

					state.glyphCount = glyphCount;
				}

				const scratchSize =
					(((state.tableLengths[KB_BLOB_TABLE_ID_GSUB] +
						state.tableLengths[KB_BLOB_TABLE_ID_GPOS] +
						state.tableLengths[KB_BLOB_TABLE_ID_GDEF]) &
						0xFFFFFFFF) *
						4) /
					2;

				const glyphLookupMatrixSizeInWords = matrixSizeInWords(
					state.lookupCount,
					state.glyphCount,
				);
				const glyphLookupSubtableMatrixSizeInWords = matrixSizeInWords(
					state.lookupSubtableCount,
					state.glyphCount,
				);

				let bump = kbAlign(0, 4) + KB_BLOB_HEADER_SIZE;
				for (let tableId = 0; tableId < KB_BLOB_TABLE_ID_COUNT; tableId++) {
					bump = kbAlign(bump, 4) + state.tableLengths[tableId];
				}
				bump = kbAlign(bump, 4) + glyphLookupMatrixSizeInWords * 4;
				bump = kbAlign(bump, 4) + glyphLookupSubtableMatrixSizeInWords * 4;
				bump = kbAlign(bump, 4) + state.lookupCount * 4;

				const outputSize = bump + 4;
				if (outputSize > KB_BLOB_SIZE_LIMIT) {
					throw kbBoundsFail("blob size", outputSize);
				}

				state.scratchSize = scratchSize & 0xFFFFFFFF;
				state.glyphLookupMatrixSizeInBytes =
					(glyphLookupMatrixSizeInWords * 4) & 0xFFFFFFFF;
				state.glyphLookupSubtableMatrixSizeInBytes =
					(glyphLookupSubtableMatrixSizeInWords * 4) & 0xFFFFFFFF;
				state.totalSize = outputSize;
			},
			KB_FOURCC_KBTS => {
				if (data.kbU32(KB_BLOB_HEADER_VERSION) != KB_BLOB_VERSION_CURRENT) {
					result = KB_LOAD_FONT_ERROR_INVALID_FONT;
				}

				font.blob = new Array<uint8>(data.length as int32);
				for (let i: int64 = 0; i < size; i++) {
					font.blob[i] = data[i];
				}
				font.hasBlob = true;

				const m: Span<uint8> = font.blob[0 .. font.blob.length];
				const preferredSubtable = selectCmapSubtableFromBlob(m, font);
				font.cmap = preferredSubtable.at;
			},
			_ => {
			},
		};
	}

	return result;
}

export function kbLoadFont(
	font: KbFont,
	state: KbLoadFontState,
	data: Readonly<Span<uint8>>,
	fontIndex: int32,
): int32 {
	try {
		return loadFontUnchecked(font, state, data, fontIndex);
	} catch (e) {
		if (e instanceof KbFontBoundsError) {
			return KB_LOAD_FONT_ERROR_OUT_OF_BOUNDS;
		}
		throw e;
	}
}
