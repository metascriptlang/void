import { KbUnpackedLookup } from "../access";

export struct KbGposStep {
	lookup: KbUnpackedLookup;
	base: int64;
	coverIndex: int64;
	glyph: int32;
	lookupList: int64;
	startIndex: int64;
	requestedSkipFlags: uint32;
	regularSkipFlags: uint32;
	onePastLastGlyphIndex: int64;
	onePastLastGlyph: int32;
}
