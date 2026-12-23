export struct KbMatrixBit {
	word: int32;
	bit: uint32;
}

export function idSequentialLookupMatrixBit(
	sequentialLookupIndex: int64,
	glyphIndex: int64,
	sequentialLookupCount: int64,
): KbMatrixBit {
	const bitsPerRow = (sequentialLookupCount + 31) & ~(31 as int64);
	const flat = glyphIndex * bitsPerRow + sequentialLookupIndex;
	return { word: (flat / 32) as int32, bit: (flat % 32) as uint32 };
}

export function idSequentialLookupMatrixWords(
	glyphCount: int64,
	sequentialLookupCount: int64,
): int32 {
	const lastLookup = sequentialLookupCount != 0 ? sequentialLookupCount - 1 : 0;
	const lastGlyph = glyphCount != 0 ? glyphCount - 1 : 0;
	return idSequentialLookupMatrixBit(lastLookup, lastGlyph, sequentialLookupCount).word + 1;
}
