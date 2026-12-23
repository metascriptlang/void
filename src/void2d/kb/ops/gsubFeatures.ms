import { kbGetLookup, kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GSUB, kbBlobTableData, kbU16 } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDoSubstitution } from "../gsub";
import { KB_GLYPH_SENTINEL } from "../glyph";
import {
	KbScratch,
	kbBeginLookupApplication,
	kbBucketEntry,
	kbBucketGlyph,
	kbBucketLength,
	kbBucketedGlyphIsValid,
	kbEndLookupApplication,
	kbFreeGlyphBucket,
	kbSortGlyphBucket,
} from "../scratch";
import {
	KB_GLYPH_FEATURE_MASK,
	KB_GLYPH_FLAG_PREF,
	KB_GLYPH_FLAG_RPHF,
	KB_SHAPER_USE,
	KB_USE_GLYPH_FEATURE_MASK,
} from "../shapeTables";
import { currentFeatureStageIndex, rebucketTouchedGlyphs } from "./stage";

export function kbBeginGsub(s: KbScratch): void {
	const storage = s.storage;
	const sortKeyInterval: uint64 = 0x10000;
	let runningSortKey: uint64 = sortKeyInterval;

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		storage.glyphs[glyph].sortKey = (runningSortKey & 0xFFFFFFFF) as uint32;
		storage.glyphs[glyph].sortKeyInterval = sortKeyInterval as uint32;

		kbBucketGlyph(s, glyph, 0);

		runningSortKey += sortKeyInterval;
		glyph = storage.glyphs[glyph].next;
	}
}

export function kbGsubFeatures(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
): void {
	const storage = s.storage;
	const lookupList = kbGetLookupList(
		m,
		m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB),
	);

	const filterMask =
		config.shaper == KB_SHAPER_USE
			? KB_USE_GLYPH_FEATURE_MASK
			: KB_GLYPH_FEATURE_MASK;

	const stageIndex = currentFeatureStageIndex(s);
	const first = config.featureStageFirstLookupIndices[stageIndex] as int32;
	const onePastLast = config.featureStageFirstLookupIndices[stageIndex +
		1] as int32;
	for (let sequentialLookupIndex = first; sequentialLookupIndex <
	onePastLast; sequentialLookupIndex++) {
		const sequentialLookup = config.sequentialLookups[sequentialLookupIndex];
		const lookupIndex = sequentialLookup.lookupIndex as int32;
		const skipFlags = sequentialLookup.skipFlags;
		const glyphFilter = sequentialLookup.glyphFilter;

		if (kbBucketLength(s, sequentialLookupIndex) != 0) {
			const packedLookup = kbGetLookup(m, lookupList, lookupIndex as int64);
			const lookupType = m.kbU16(packedLookup);
			const lookupTypeIs8 = lookupType == 8;

			if (lookupType >= 4) {
				kbSortGlyphBucket(s, sequentialLookupIndex);
			}

			const count = kbBucketLength(s, sequentialLookupIndex);
			for (let step = 0; step < count; step++) {
				const position = lookupTypeIs8 ? count - 1 - step : step;
				const entry = kbBucketEntry(s, sequentialLookupIndex, position);

				if (kbBucketedGlyphIsValid(entry)) {
					const glyph = entry.glyph;
					const featureValue = entry.featureValue;
					const glyphFlags = storage.glyphs[glyph].flags;
					const prev = storage.glyphs[glyph].prev;

					kbBeginLookupApplication(s, glyph);
					const effectiveGlyphFilter = glyphFilter & filterMask;

					if ((glyphFlags & effectiveGlyphFilter) == effectiveGlyphFilter) {
						s.frames[0] = {
							inputGlyph: glyph,
							startIndex: 0,
							lookupIndex,
							subtableIndex: 0,
							records: 0,
							recordCount: 0,
							recordIndex: 0,
						};
						s.frameCount = 1;

						while (s.frameCount != 0) {
							const generatedGlyphFlags =
								glyphFilter & (KB_GLYPH_FLAG_RPHF | KB_GLYPH_FLAG_PREF);
							kbDoSubstitution(
								s,
								lookupList,
								sequentialLookupIndex,
								featureValue as int32,
								false,
								skipFlags,
								generatedGlyphFlags,
							);
						}
					}

					const end = kbEndLookupApplication(s);
					rebucketTouchedGlyphs(
						s,
						storage.glyphs[prev].next,
						end,
						sequentialLookupIndex,
					);
				}
			}
		}

		kbFreeGlyphBucket(s, sequentialLookupIndex);
	}

	s.sequentialLookupIndexIndex = onePastLast as uint32;
}
