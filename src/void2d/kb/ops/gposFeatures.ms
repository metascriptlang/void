import { kbGetLookup, kbGetLookupList, kbUnpackLookup } from "../access";
import { KB_BLOB_TABLE_ID_GDEF, KB_BLOB_TABLE_ID_GPOS, kbBlobTableData, kbU16 } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDoSingleAdjustment } from "../gpos";
import {
	KbScratch,
	kbBeginLookupApplication,
	kbBucketEntry,
	kbBucketLength,
	kbBucketedGlyphIsValid,
	kbEndLookupApplication,
	kbFreeGlyphBucket,
	kbSortGlyphBucket,
} from "../scratch";
import { currentFeatureStageIndex, rebucketTouchedGlyphs } from "./stage";

export function kbGposFeatures(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
): void {
	const gpos = m.kbBlobTableData(KB_BLOB_TABLE_ID_GPOS);
	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);
	const lookupList = kbGetLookupList(m, gpos);

	const stageIndex = currentFeatureStageIndex(s);
	const first = config.featureStageFirstLookupIndices[stageIndex] as int32;
	const onePastLast = config.featureStageFirstLookupIndices[stageIndex +
		1] as int32;
	for (let sequentialLookupIndex = first; sequentialLookupIndex <
	onePastLast; sequentialLookupIndex++) {
		const sequentialLookup = config.sequentialLookups[sequentialLookupIndex];
		const lookupIndex = sequentialLookup.lookupIndex as int32;
		const skipFlags = sequentialLookup.skipFlags;

		if (kbBucketLength(s, sequentialLookupIndex) != 0) {
			const packedLookup = kbGetLookup(m, lookupList, lookupIndex as int64);
			const lookup = kbUnpackLookup(m, gdef, packedLookup);

			if (m.kbU16(packedLookup) >= 2) {
				kbSortGlyphBucket(s, sequentialLookupIndex);
			}

			const count = kbBucketLength(s, sequentialLookupIndex);
			for (let entryIndex = 0; entryIndex < count; entryIndex++) {
				const entry = kbBucketEntry(s, sequentialLookupIndex, entryIndex);

				if (kbBucketedGlyphIsValid(entry)) {
					const glyph = entry.glyph;
					kbBeginLookupApplication(s, glyph);

					for (let subtableIndex = 0; subtableIndex <
					lookup.subtableCount; subtableIndex++) {
						const subtableOffset =
							lookup.subtableOffsets + (subtableIndex as int64) * 2;
						const subtable = packedLookup + m.kbU16(subtableOffset);
						if (
							kbDoSingleAdjustment(
								s,
								lookupList,
								lookupIndex as int64,
								subtableIndex as int64,
								lookup,
								subtable,
								glyph,
								0,
								skipFlags,
							)
						) {
							break;
						}
					}

					const end = kbEndLookupApplication(s);
					rebucketTouchedGlyphs(s, glyph, end, sequentialLookupIndex);
				}
			}
		}

		kbFreeGlyphBucket(s, sequentialLookupIndex);
	}
}
