import { kbGetLookup, kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GSUB, kbBlobTableData, kbU16 } from "../blob";
import { KbSequentialLookup, KbShapeConfig } from "../config";
import { kbDoSubstitution } from "../gsub";
import { KB_GLYPH_SENTINEL } from "../glyph";
import {
	KbBucketed,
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
import { currentStageLookups, rebucketTouchedGlyphs } from "./stage";

const SORT_KEY_INTERVAL: uint32 = 0x10000;

export function kbBeginGsub(s: KbScratch): void {
	const glyphs = s.storage.glyphs;
	let runningSortKey: uint64 = SORT_KEY_INTERVAL;

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		glyphs[glyph].sortKey = (runningSortKey & 0xFFFFFFFF) as uint32;
		glyphs[glyph].sortKeyInterval = SORT_KEY_INTERVAL;
		kbBucketGlyph(s, glyph, 0);

		runningSortKey += SORT_KEY_INTERVAL;
		glyph = glyphs[glyph].next;
	}
}

function substituteAt(
	s: KbScratch,
	lookupList: int64,
	sequentialLookupIndex: int32,
	sequentialLookup: Readonly<KbSequentialLookup>,
	entry: Readonly<KbBucketed>,
): void {
	s.frames[0] = {
		inputGlyph: entry.glyph,
		startIndex: 0,
		lookupIndex: sequentialLookup.lookupIndex as int32,
		subtableIndex: 0,
		records: 0,
		recordCount: 0,
		recordIndex: 0,
	};
	s.frameCount = 1;

	while (s.frameCount != 0) {
		kbDoSubstitution(
			s,
			lookupList,
			sequentialLookupIndex,
			entry.featureValue as int32,
			false,
			sequentialLookup.skipFlags,
			sequentialLookup.glyphFilter & (KB_GLYPH_FLAG_RPHF | KB_GLYPH_FLAG_PREF),
		);
	}
}

export function kbGsubFeatures(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	config: KbShapeConfig,
): void {
	const glyphs = s.storage.glyphs;
	const lookupList = kbGetLookupList(m, m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB));
	const filterMask =
		config.shaper == KB_SHAPER_USE ? KB_USE_GLYPH_FEATURE_MASK : KB_GLYPH_FEATURE_MASK;

	const lookups = currentStageLookups(s, config);
	for (let index = lookups.first; index < lookups.onePastLast; index++) {
		if (kbBucketLength(s, index) != 0) {
			const sequentialLookup = config.sequentialLookups[index];
			const lookupType = m.kbU16(kbGetLookup(m, lookupList, sequentialLookup.lookupIndex));
			if (lookupType >= 4) {
				kbSortGlyphBucket(s, index);
			}

			const backward = lookupType == 8;
			const requiredFlags = sequentialLookup.glyphFilter & filterMask;
			const count = kbBucketLength(s, index);
			for (let step = 0; step < count; step++) {
				const entry = kbBucketEntry(s, index, backward ? count - 1 - step : step);
				if (kbBucketedGlyphIsValid(entry)) {
					const prev = glyphs[entry.glyph].prev;
					kbBeginLookupApplication(s, entry.glyph);
					if ((glyphs[entry.glyph].flags & requiredFlags) == requiredFlags) {
						substituteAt(s, lookupList, index, sequentialLookup, entry);
					}
					rebucketTouchedGlyphs(s, glyphs[prev].next, kbEndLookupApplication(s), index);
				}
			}
		}

		kbFreeGlyphBucket(s, index);
	}

	s.sequentialLookupIndexIndex = lookups.onePastLast as uint32;
}
