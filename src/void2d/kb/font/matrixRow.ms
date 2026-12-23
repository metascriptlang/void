import { kbBoundsFail, kbGlyphLookupMatrixIndex, kbU16, kbUn16, kbU32, kbSetU32 } from "../blob";

export const KB_CLASSES_INCLUDED_WORDS: int32 = 32;
const KB_CLASSES_INCLUDED_LENGTH: int64 = 1024;

function setMatrixBit(
	m: Span<uint8>,
	matrix: int64,
	row: int64,
	glyphId: int64,
	glyphCount: int64,
): void {
	const index = kbGlyphLookupMatrixIndex(row, glyphId, glyphCount);
	const at = matrix + index.word * 4;
	m.kbSetU32(at, m.kbU32(at) | ((1 as int64) << index.bit));
}

export function markMatrixCoverage(
	m: Span<uint8>,
	matrix: int64,
	row: int64,
	glyphCount: int64,
	coverage: int64,
): void {
	if (coverage != 0) {
		match (m.kbU16(coverage)) {
			1 => {
				const glyphIds = coverage + 4;
				for (let glyphIndex: int64 = 0; glyphIndex <
				m.kbUn16(coverage + 2); glyphIndex++) {
					const glyphId = m.kbUn16(glyphIds + glyphIndex * 2);
					if (glyphId < glyphCount) {
						setMatrixBit(m, matrix, row, glyphId, glyphCount);
					}
				}
			},
			2 => {
				const ranges = coverage + 4;
				for (let rangeIndex: int64 = 0; rangeIndex <
				m.kbUn16(coverage + 2); rangeIndex++) {
					const range = ranges + rangeIndex * 6;
					for (let glyphId = m.kbUn16(range); glyphId <
					m.kbUn16(range + 2) + 1; glyphId++) {
						if (glyphId < glyphCount) {
							setMatrixBit(m, matrix, row, glyphId, glyphCount);
						}
					}
				}
			},
			_ => {
			},
		};
	}
}

function classIncluded(classesIncluded: int32[], classId: int64): boolean {
	if (classId >= KB_CLASSES_INCLUDED_LENGTH) {
		throw kbBoundsFail("class past ClassesIncluded", classId);
	}
	return (
		(classesIncluded[classId / 32] & (1 << ((classId % 32) as int32))) != 0
	);
}

function includeClass(classesIncluded: int32[], classId: int64): void {
	if (classId < KB_CLASSES_INCLUDED_LENGTH) {
		classesIncluded[classId / 32] |= 1 << ((classId % 32) as int32);
	}
}

export function markMatrixClassDef(
	m: Span<uint8>,
	matrix: int64,
	row: int64,
	glyphCount: int64,
	classDefBase: int64,
	classesIncluded: int32[],
): void {
	if (classDefBase != 0) {
		match (m.kbU16(classDefBase)) {
			1 => {
				const glyphClasses = classDefBase + 6;
				for (let glyphIndex: int64 = 0; glyphIndex <
				m.kbUn16(classDefBase + 4); glyphIndex++) {
					const glyphId = m.kbUn16(classDefBase + 2) + glyphIndex;
					const glyphClass = m.kbUn16(glyphClasses + glyphIndex * 2);

					if (
						glyphId >= KB_CLASSES_INCLUDED_LENGTH ||
						classIncluded(classesIncluded, glyphClass)
					) {
						setMatrixBit(m, matrix, row, glyphId, glyphCount);
					}
				}
			},
			2 => {
				const ranges = classDefBase + 4;
				for (let rangeIndex: int64 = 0; rangeIndex <
				m.kbUn16(classDefBase + 2); rangeIndex++) {
					const range = ranges + rangeIndex * 6;
					const rangeClass = m.kbUn16(range + 4);

					if (
						rangeClass >= KB_CLASSES_INCLUDED_LENGTH ||
						classIncluded(classesIncluded, rangeClass)
					) {
						let onePastLastGlyphId = m.kbUn16(range + 2) + 1;
						if (onePastLastGlyphId > glyphCount) {
							onePastLastGlyphId = glyphCount;
						}

						for (let glyphId = m.kbUn16(range); glyphId <
						onePastLastGlyphId; glyphId++) {
							setMatrixBit(m, matrix, row, glyphId, glyphCount);
						}
					}
				}
			},
			_ => {
			},
		};
	}
}

export function markMatrixGlyphIds(
	m: Span<uint8>,
	matrix: int64,
	row: int64,
	glyphCount: int64,
	glyphIds: int64,
	count: int64,
): void {
	for (let glyphIndex: int64 = 0; glyphIndex < count; glyphIndex++) {
		const glyphId = m.kbUn16(glyphIds + glyphIndex * 2);
		setMatrixBit(m, matrix, row, glyphId, glyphCount);
	}
}

export function markMatrixCoverages(
	m: Span<uint8>,
	matrix: int64,
	row: int64,
	glyphCount: int64,
	base: int64,
	coverageOffsets: int64,
	count: int64,
): void {
	for (let coverageIndex: int64 = 0; coverageIndex < count; coverageIndex++) {
		const coverage = base + m.kbUn16(coverageOffsets + coverageIndex * 2);
		markMatrixCoverage(m, matrix, row, glyphCount, coverage);
	}
}

export function includeClasses(
	classesIncluded: int32[],
	m: Span<uint8>,
	classIds: int64,
	count: int64,
): void {
	for (let classIndex: int64 = 0; classIndex < count; classIndex++) {
		includeClass(classesIncluded, m.kbUn16(classIds + classIndex * 2));
	}
}
