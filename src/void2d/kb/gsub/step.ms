import { KbUnpackedLookup } from "../access";
import { KbScratch, kbGsubMutate } from "../scratch";

export struct KbGsubStep {
	lookup: KbUnpackedLookup;
	subtable: int64;
	coverIndex: int64;
	frameIndex: int32;
	currentGlyph: int32;
	sequentialLookupIndex: int32;
	featureValue: int32;
	checkOnly: boolean;
	regularSkipFlags: uint32;
	sequenceSkipFlags: uint32;
	generatedGlyphFlags: uint32;
	result: uint32;
	onePastLastGlyphOffset: int64;
	onePastLastGlyph: int32;
}

export function mutateCurrent(
	this step: Readonly<KbGsubStep>,
	s: KbScratch,
	id: int32,
	flags: uint32,
): void {
	kbGsubMutate(
		s,
		step.currentGlyph,
		step.sequentialLookupIndex,
		id as uint16,
		step.generatedGlyphFlags | flags,
	);
}
