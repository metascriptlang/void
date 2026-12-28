import {
	kbBoundsFail,
	kbGlyphLookupMatrixIndex,
	kbSetU32,
	kbU16,
	kbU32,
	kbUn16,
} from "../blob";
import { KbLoadBudget } from "../swap";

export const KB_CLASSES_INCLUDED_WORDS: int32 = 32;
const KB_CLASSES_INCLUDED_LENGTH: int64 = 1024;

export struct KbMatrixRow {
	budget: KbLoadBudget;
	matrix: int64;
	row: int64;
	glyphCount: int64;
}

function setMatrixBit(this row: KbMatrixRow, m: Span<uint8>, glyphId: int64): void {
	const index = kbGlyphLookupMatrixIndex(row.row, glyphId, row.glyphCount);
	const at = row.matrix + index.word * 4;
	m.kbSetU32(at, m.kbU32(at) | ((1 as int64) << index.bit));
}

export function markMatrixCoverage(
	this row: KbMatrixRow,
	m: Span<uint8>,
	coverage: int64,
): void {
	if (coverage == 0) {
		return;
	}
	match (m.kbU16(coverage)) {
		1 => {
			const glyphIds = coverage + 4;
			const glyphIdCount = m.kbUn16(coverage + 2);
			row.budget.spend(glyphIdCount);
			for (let glyphIndex: int64 = 0; glyphIndex < glyphIdCount; glyphIndex++) {
				const glyphId = m.kbUn16(glyphIds + glyphIndex * 2);
				if (glyphId < row.glyphCount) {
					row.setMatrixBit(m, glyphId);
				}
			}
		},
		2 => {
			const ranges = coverage + 4;
			const rangeCount = m.kbUn16(coverage + 2);
			for (let rangeIndex: int64 = 0; rangeIndex < rangeCount; rangeIndex++) {
				const range = ranges + rangeIndex * 6;
				const firstGlyphId = m.kbUn16(range);
				const onePastLastGlyphId = m.kbUn16(range + 2) + 1;
				row.budget.spend(Math.max(onePastLastGlyphId - firstGlyphId, 0));
				for (let glyphId = firstGlyphId; glyphId < onePastLastGlyphId; glyphId++) {
					if (glyphId < row.glyphCount) {
						row.setMatrixBit(m, glyphId);
					}
				}
			}
		},
		_ => {
		},
	};
}

function classIncluded(classesIncluded: int32[], classId: int64): boolean {
	if (classId >= KB_CLASSES_INCLUDED_LENGTH) {
		throw kbBoundsFail("class past ClassesIncluded", classId);
	}
	return (classesIncluded[classId / 32] & (1 << ((classId % 32) as int32))) != 0;
}

function includeClass(classesIncluded: int32[], classId: int64): void {
	if (classId < KB_CLASSES_INCLUDED_LENGTH) {
		classesIncluded[classId / 32] |= 1 << ((classId % 32) as int32);
	}
}

export function includeClasses(
	this row: KbMatrixRow,
	classesIncluded: int32[],
	m: Span<uint8>,
	classIds: int64,
	count: int64,
): void {
	row.budget.spend(count);
	for (let classIndex: int64 = 0; classIndex < count; classIndex++) {
		includeClass(classesIncluded, m.kbUn16(classIds + classIndex * 2));
	}
}

export function markMatrixClassDef(
	this row: KbMatrixRow,
	m: Span<uint8>,
	classDefBase: int64,
	classesIncluded: int32[],
): void {
	if (classDefBase == 0) {
		return;
	}
	match (m.kbU16(classDefBase)) {
		1 => {
			const firstGlyphId = m.kbUn16(classDefBase + 2);
			const glyphClassCount = m.kbUn16(classDefBase + 4);
			const glyphClasses = classDefBase + 6;
			row.budget.spend(glyphClassCount);
			for (let glyphIndex: int64 = 0; glyphIndex < glyphClassCount; glyphIndex++) {
				const glyphId = firstGlyphId + glyphIndex;
				const glyphClass = m.kbUn16(glyphClasses + glyphIndex * 2);

				if (
					glyphId >= KB_CLASSES_INCLUDED_LENGTH ||
					classIncluded(classesIncluded, glyphClass)
				) {
					row.setMatrixBit(m, glyphId);
				}
			}
		},
		2 => {
			const ranges = classDefBase + 4;
			const rangeCount = m.kbUn16(classDefBase + 2);
			for (let rangeIndex: int64 = 0; rangeIndex < rangeCount; rangeIndex++) {
				const range = ranges + rangeIndex * 6;
				const rangeClass = m.kbUn16(range + 4);

				if (
					rangeClass >= KB_CLASSES_INCLUDED_LENGTH ||
					classIncluded(classesIncluded, rangeClass)
				) {
					const firstGlyphId = m.kbUn16(range);
					const onePastLastGlyphId = Math.min(m.kbUn16(range + 2) + 1, row.glyphCount);
					row.budget.spend(Math.max(onePastLastGlyphId - firstGlyphId, 0));
					for (let glyphId = firstGlyphId; glyphId < onePastLastGlyphId; glyphId++) {
						row.setMatrixBit(m, glyphId);
					}
				}
			}
		},
		_ => {
		},
	};
}

export function markMatrixGlyphIds(
	this row: KbMatrixRow,
	m: Span<uint8>,
	glyphIds: int64,
	count: int64,
): void {
	row.budget.spend(count);
	for (let glyphIndex: int64 = 0; glyphIndex < count; glyphIndex++) {
		row.setMatrixBit(m, m.kbUn16(glyphIds + glyphIndex * 2));
	}
}

export function markMatrixCoverages(
	this row: KbMatrixRow,
	m: Span<uint8>,
	base: int64,
	coverageOffsets: int64,
	count: int64,
): void {
	row.budget.spend(count);
	for (let coverageIndex: int64 = 0; coverageIndex < count; coverageIndex++) {
		row.markMatrixCoverage(m, base + m.kbUn16(coverageOffsets + coverageIndex * 2));
	}
}
