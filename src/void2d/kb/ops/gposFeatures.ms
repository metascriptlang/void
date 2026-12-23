import { KbUnpackedLookup, kbGetLookup, kbGetLookupList, kbUnpackLookup } from "../access";
import { KB_BLOB_TABLE_ID_GDEF, KB_BLOB_TABLE_ID_GPOS, kbBlobTableData, kbU16 } from "../blob";
import { KbSequentialLookup, KbShapeConfig } from "../config";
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
import { currentStageLookups, rebucketTouchedGlyphs } from "./stage";

function adjustAt(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	lookupList: int64,
	packedLookup: int64,
	lookup: Readonly<KbUnpackedLookup>,
	sequentialLookup: Readonly<KbSequentialLookup>,
	glyph: int32,
): void {
	for (let subtableIndex: int64 = 0; subtableIndex < lookup.subtableCount; subtableIndex++) {
		const subtable = packedLookup + m.kbU16(lookup.subtableOffsets + subtableIndex * 2);
		const adjusted = kbDoSingleAdjustment(
			s,
			lookupList,
			sequentialLookup.lookupIndex as int64,
			subtableIndex,
			lookup,
			subtable,
			glyph,
			0,
			sequentialLookup.skipFlags,
		);
		if (adjusted) {
			return;
		}
	}
}

export function kbGposFeatures(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	config: KbShapeConfig,
): void {
	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);
	const lookupList = kbGetLookupList(m, m.kbBlobTableData(KB_BLOB_TABLE_ID_GPOS));

	const lookups = currentStageLookups(s, config);
	for (let index = lookups.first; index < lookups.onePastLast; index++) {
		if (kbBucketLength(s, index) != 0) {
			const sequentialLookup = config.sequentialLookups[index];
			const packedLookup = kbGetLookup(m, lookupList, sequentialLookup.lookupIndex);
			const lookup = kbUnpackLookup(m, gdef, packedLookup);
			if (m.kbU16(packedLookup) >= 2) {
				kbSortGlyphBucket(s, index);
			}

			const count = kbBucketLength(s, index);
			for (let entryIndex = 0; entryIndex < count; entryIndex++) {
				const entry = kbBucketEntry(s, index, entryIndex);
				if (kbBucketedGlyphIsValid(entry)) {
					kbBeginLookupApplication(s, entry.glyph);
					adjustAt(s, m, lookupList, packedLookup, lookup, sequentialLookup, entry.glyph);
					rebucketTouchedGlyphs(s, entry.glyph, kbEndLookupApplication(s), index);
				}
			}
		}

		kbFreeGlyphBucket(s, index);
	}
}
