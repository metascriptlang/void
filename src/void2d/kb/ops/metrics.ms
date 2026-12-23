import {
	KB_BLOB_TABLE_ID_HEAD,
	KB_BLOB_TABLE_ID_HHEA,
	KB_BLOB_TABLE_ID_HMTX,
	KB_BLOB_TABLE_ID_HVAR,
	kbBlobTableData,
	kbU16,
	kbU32,
	kbU8,
} from "../blob";
import { KbShapeConfig } from "../config";
import { KB_GLYPH_CLASS_MARK, KB_GLYPH_SENTINEL } from "../glyph";
import { kbItemVariationStoreDelta, kbRound32 } from "../resolve";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_GENERATED_BY_GSUB,
	KB_SHAPER_MYANMAR,
	KB_SHAPER_USE,
	KB_UNICODE_FLAG_DEFAULT_IGNORABLE,
} from "../shapeTables";

export function kbGposMetrics(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
): void {
	const storage = s.storage;
	const clearMarkAdvances =
		config.shaper == KB_SHAPER_MYANMAR || config.shaper == KB_SHAPER_USE;

	const hea = m.kbBlobTableData(KB_BLOB_TABLE_ID_HHEA);
	const mtx = m.kbBlobTableData(KB_BLOB_TABLE_ID_HMTX);
	const hvar = m.kbBlobTableData(KB_BLOB_TABLE_ID_HVAR);
	const hvarStore = hvar != 0 ? hvar + m.kbU32(hvar + 4) : 0;

	const hasLongMetrics = hea != 0 && mtx != 0;
	const metricCount = hasLongMetrics ? m.kbU16(hea + 34) as int64 : 0;

	let defaultAdvance: int32 = 1024;
	const head = m.kbBlobTableData(KB_BLOB_TABLE_ID_HEAD);
	if (head != 0) {
		defaultAdvance = m.kbU16(head + 18) / 2;
	}

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		storage.glyphs[glyph].markOrdering = 0;

		let advance = defaultAdvance;
		if (hasLongMetrics) {
			const id = storage.glyphs[glyph].id as int64;

			if (
				(storage.glyphs[glyph].flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) == 0 &&
				(storage.glyphs[glyph].unicodeFlags &
					KB_UNICODE_FLAG_DEFAULT_IGNORABLE) !=
					0
			) {
				advance = 0;
			} else if (id < metricCount) {
				advance = m.kbU16(mtx + id * 4);
			} else {
				advance = m.kbU16(mtx + (metricCount - 1) * 4);
			}
		}

		if (hvar != 0) {
			let outerIndex: int64 = 0;
			let innerIndex: int64 = storage.glyphs[glyph].id as int64;

			const advanceMapOffset = m.kbU32(hvar + 8);
			if (advanceMapOffset != 0) {
				const map = hvar + advanceMapOffset;
				let mapCount: int64 = 0;
				let entries: int64 = 0;

				match (m.kbU8(map)) {
					0 => {
						mapCount = m.kbU16(map + 2);
						entries = map + 4;
					},
					1 => {
						mapCount = m.kbU32(map + 2);
						entries = map + 6;
					},
					_ => {
					},
				};

				if (mapCount != 0) {
					const mapLookupIndex =
						innerIndex < mapCount ? innerIndex : mapCount - 1;
					const entryFormat = m.kbU8(map + 1);
					const bytesPerEntry = ((entryFormat >> 4) & 3) + 1;
					const bitsPerInnerIndex = (entryFormat & 0xF) + 1;

					const at = entries + mapLookupIndex * bytesPerEntry;
					const lookupEntry: int64 = match (bytesPerEntry) {
						1 => m.kbU8(at) as int64,
						2 => m.kbU16(at) as int64,
						4 => m.kbU32(at),
						_ => 0,
					};

					innerIndex =
						lookupEntry & (((1 as int64) << (bitsPerInnerIndex as int64)) - 1);
					outerIndex = lookupEntry >> (bitsPerInnerIndex as int64);
				}
			}

			const delta: float32 = s.hasVariationVector
				? kbItemVariationStoreDelta(
						m,
						hvarStore,
						outerIndex,
						innerIndex,
						s.variationVectorNormalized,
					)
				: 0;
			advance = (advance + kbRound32(delta)) & 0xFFFF;
		}

		if (
			!clearMarkAdvances ||
			(storage.glyphs[glyph].classValue as int32) != KB_GLYPH_CLASS_MARK
		) {
			storage.glyphs[glyph].advanceX = advance;
		}

		glyph = storage.glyphs[glyph].next;
	}
}
