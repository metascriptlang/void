import { KbShapeConfig } from "../config";
import { KbScratch, kbBucketGlyph, kbUnbucketGlyph } from "../scratch";

export struct KbLookupRange {
	first: int32;
	onePastLast: int32;
}

export function currentStageLookups(s: KbScratch, config: KbShapeConfig): KbLookupRange {
	const stageIndex = (s.featureStagesRead as int32) - 1;
	return {
		first: config.featureStageFirstLookupIndices[stageIndex] as int32,
		onePastLast: config.featureStageFirstLookupIndices[stageIndex + 1] as int32,
	};
}

// The GsubRebucketTouchedGlyphs block of kbts__GsubFeatures, repeated in kbts__GposFeatures.
export function rebucketTouchedGlyphs(
	s: KbScratch,
	first: int32,
	onePastLast: int32,
	sequentialLookupIndex: int32,
): void {
	const glyphs = s.storage.glyphs;
	let matched = first;
	while (matched != onePastLast) {
		if (
			glyphs[matched].bucketedPlusOne != 0 &&
			(glyphs[matched].bucketedBucketIndex as int32) == sequentialLookupIndex
		) {
			kbUnbucketGlyph(s, matched);
			kbBucketGlyph(s, matched, sequentialLookupIndex + 1);
		}
		matched = glyphs[matched].next;
	}
}
