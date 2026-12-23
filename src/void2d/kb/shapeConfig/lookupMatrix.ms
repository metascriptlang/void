function idSequentialLookupMatrixFlatBit(
	sequentialLookupIndex: int64,
	glyphIndex: int64,
	sequentialLookupCount: int64,
): int64 {
	const bitsPerRow = (sequentialLookupCount + 31) & ~(31 as int64);
	return glyphIndex * bitsPerRow + sequentialLookupIndex;
}

export function kbIdSequentialLookupMatrixWord(
	sequentialLookupIndex: int64,
	glyphIndex: int64,
	sequentialLookupCount: int64,
): int64 {
	return (
		idSequentialLookupMatrixFlatBit(
			sequentialLookupIndex,
			glyphIndex,
			sequentialLookupCount,
		) / 32
	);
}

export function idSequentialLookupMatrixBit(
	sequentialLookupIndex: int64,
	glyphIndex: int64,
	sequentialLookupCount: int64,
): int64 {
	return (
		idSequentialLookupMatrixFlatBit(
			sequentialLookupIndex,
			glyphIndex,
			sequentialLookupCount,
		) % 32
	);
}
