import {
	KB_BLOB_HEADER_LOOKUP_COUNT,
	KB_BLOB_HEADER_LOOKUP_SUBTABLE_COUNT,
	KB_BLOB_HEADER_MAGIC,
	KB_BLOB_HEADER_SIZE,
	KB_BLOB_HEADER_TABLES,
	KB_BLOB_HEADER_VERSION,
	KB_BLOB_TABLE_ID_COUNT,
	KB_BLOB_TABLE_ID_MAXP,
	KB_BLOB_VERSION_CURRENT,
	KB_FOURCC_KBTS,
	KB_LOAD_FONT_ERROR_INVALID_FONT,
	KB_LOAD_FONT_ERROR_NEED_TO_CREATE_BLOB,
	KB_LOAD_FONT_ERROR_NONE,
	KB_LOAD_FONT_ERROR_OUT_OF_BOUNDS,
	KbFontBoundsError,
	kbAlign,
	kbSetU32,
	kbBlobTableLength,
} from "../blob";
import { kbNewSwapContext } from "../swap";
import { KbFont } from "./kbFont";
import { KbLoadFontState, kbNewLoadFontState, kbLoadFont } from "./loadFont";
import { swapHeadAndTables, swapGdefDefinitions, swapLookupLists } from "./swapTables";
import { swapVariationTables } from "./swapVariations";
import { bakeMatrices } from "./bakeMatrices";

function placeBlobUnchecked(
	font: KbFont,
	state: KbLoadFontState,
	data: Readonly<Span<uint8>>,
): int32 {
	let result = KB_LOAD_FONT_ERROR_NONE;

	if (state.totalSize != 0) {
		font.blob = new Array<uint8>(state.totalSize as int32);
		const m: Span<uint8> = font.blob[0 .. font.blob.length];

		let bump = KB_BLOB_HEADER_SIZE;

		m.kbSetU32(KB_BLOB_HEADER_MAGIC, KB_FOURCC_KBTS);
		m.kbSetU32(KB_BLOB_HEADER_VERSION, KB_BLOB_VERSION_CURRENT);
		m.kbSetU32(KB_BLOB_HEADER_LOOKUP_COUNT, state.lookupCount);
		m.kbSetU32(KB_BLOB_HEADER_LOOKUP_SUBTABLE_COUNT, state.lookupSubtableCount);

		for (let tableId = 0; tableId < KB_BLOB_TABLE_ID_COUNT; tableId++) {
			const inOffset = state.tableOffsets[tableId];
			const inLength = state.tableLengths[tableId];
			const outTable = KB_BLOB_HEADER_TABLES + (tableId as int64) * 8;

			const tableBase = kbAlign(bump, 4);
			bump = tableBase + inLength;
			m.kbSetU32(outTable, tableBase);
			m.kbSetU32(outTable + 4, inLength);

			for (let i: int64 = 0; i < inLength; i++) {
				m[tableBase + i] = data[inOffset + i];
			}
		}

		if (swapHeadAndTables(m, font)) {
			result = KB_LOAD_FONT_ERROR_INVALID_FONT;
		}

		const c = kbNewSwapContext(state.totalSize, state.scratchSize / 4);

		if (swapVariationTables(m, c)) {
			result = KB_LOAD_FONT_ERROR_INVALID_FONT;
		}

		swapGdefDefinitions(m, c);
		swapLookupLists(m, c);

		if (
			result == KB_LOAD_FONT_ERROR_NONE &&
			m.kbBlobTableLength(KB_BLOB_TABLE_ID_MAXP) != 0
		) {
			bakeMatrices(m, state, bump);
		}
	}

	return result;
}

function kbPlaceBlob(
	font: KbFont,
	state: KbLoadFontState,
	data: Readonly<Span<uint8>>,
): int32 {
	let result = KB_LOAD_FONT_ERROR_NONE;
	try {
		result = placeBlobUnchecked(font, state, data);
	} catch (e) {
		if (e instanceof KbFontBoundsError) {
			result = KB_LOAD_FONT_ERROR_OUT_OF_BOUNDS;
		} else {
			throw e;
		}
	}
	if (result != KB_LOAD_FONT_ERROR_NONE) {
		font.hasBlob = false;
	}
	font.error = result;
	return result;
}

export function kbFontFromMemory(
	data: Readonly<Span<uint8>>,
	fontIndex: int32,
): KbFont {
	const font = new KbFont();
	if (data.length > 0) {
		const state = kbNewLoadFontState();
		const error = kbLoadFont(font, state, data, fontIndex);

		match (error) {
			KB_LOAD_FONT_ERROR_NEED_TO_CREATE_BLOB => {
				kbPlaceBlob(font, state, data);
			},
			KB_LOAD_FONT_ERROR_OUT_OF_BOUNDS => {
				font.error = error;
			},
			_ => {
			},
		};
	}
	return font;
}
