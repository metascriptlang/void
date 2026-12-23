import { KbScratch, kbBucketGlyph, kbUnbucketGlyph } from "../scratch";

export function currentFeatureStageIndex(s: KbScratch): int32 {
	return (s.featureStagesRead as int32) - 1;
}

// The GsubRebucketTouchedGlyphs block of kbts__GsubFeatures, repeated in kbts__GposFeatures.
export function rebucketTouchedGlyphs(
	s: KbScratch,
	first: int32,
	onePastLast: int32,
	sequentialLookupIndex: int32,
): void {
	const storage = s.storage;
	let matched = first;
	while (matched != onePastLast) {
		if (
			storage.glyphs[matched].bucketedPlusOne != 0 &&
			(storage.glyphs[matched].bucketedBucketIndex as int32) ==
				sequentialLookupIndex
		) {
			kbUnbucketGlyph(s, matched);
			kbBucketGlyph(s, matched, sequentialLookupIndex + 1);
		}
		matched = storage.glyphs[matched].next;
	}
}
