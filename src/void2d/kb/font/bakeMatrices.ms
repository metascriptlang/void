import {
	KB_BLOB_HEADER_GLYPH_COUNT,
	KB_BLOB_HEADER_GLYPH_LOOKUP_MATRIX_OFFSET,
	KB_BLOB_HEADER_GLYPH_LOOKUP_SUBTABLE_MATRIX_OFFSET,
	KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET,
	KB_BLOB_HEADER_LOOKUP_SUBTABLE_INDEX_OFFSETS_OFFSET,
	KB_BLOB_TABLE_ID_GDEF,
	KB_BLOB_TABLE_ID_GPOS,
	KB_BLOB_TABLE_ID_GSUB,
	kbAlign,
	kbBoundsFail,
	kbU16,
	kbUn16,
	kbU32,
	kbSetU32,
	kbBlobTableOffset,
	kbBlobTableLength,
	kbBlobTableData,
} from "../blob";
import {
	kbGetChainedClassSequenceRule,
	kbGetChainedClassSequenceRuleSet,
	kbGetChainedSequenceRule,
	kbGetClassSequenceRule,
	kbGetClassSequenceRuleSet,
	kbGetLigature,
	kbGetLigatureSet,
	kbGetLookup,
	kbGetLookupList,
	kbGetSequenceRule,
	kbGetSequenceRuleSet,
	kbLookupBeginsWithCoverage,
	kbUnpackChainedSequenceContext3,
	kbUnpackChainedSequenceRule,
	kbUnpackLookup,
	kbUnpackReverseChainSubstitution,
} from "../access";
import { KbLoadBudget } from "../swap";
import { KbLoadFontState } from "./loadFont";
import {
	KB_CLASSES_INCLUDED_WORDS,
	KbMatrixRow,
	markMatrixCoverage,
	markMatrixClassDef,
	markMatrixGlyphIds,
	markMatrixCoverages,
	includeClasses,
} from "./matrixRow";

function newClassesIncluded(): int32[] {
	return new Array<int32>(KB_CLASSES_INCLUDED_WORDS);
}

function bakeLigatures(this row: KbMatrixRow, m: Span<uint8>, base: int64): void {
	const setCount = m.kbUn16(base + 4);
	for (let setIndex: int64 = 0; setIndex < setCount; setIndex++) {
		const set = kbGetLigatureSet(m, base, setIndex);
		const ligatureCount = m.kbUn16(set);
		for (let ligatureIndex: int64 = 0; ligatureIndex < ligatureCount; ligatureIndex++) {
			const ligature = kbGetLigature(m, set, ligatureIndex);
			row.markMatrixGlyphIds(m, ligature + 4, m.kbUn16(ligature + 2) - 1);
		}
	}
}

function bakeSequenceContext(this row: KbMatrixRow, m: Span<uint8>, base: int64): int64 {
	let coverage: int64 = 0;
	match (m.kbU16(base)) {
		1 => {
			const setCount = m.kbUn16(base + 4);
			for (let setIndex: int64 = 0; setIndex < setCount; setIndex++) {
				const set = kbGetSequenceRuleSet(m, base, setIndex);
				if (set != 0) {
					const ruleCount = m.kbUn16(set);
					for (let ruleIndex: int64 = 0; ruleIndex < ruleCount; ruleIndex++) {
						const rule = kbGetSequenceRule(m, set, ruleIndex);
						row.markMatrixGlyphIds(m, rule + 4, m.kbUn16(rule) - 1);
					}
				}
			}
		},
		2 => {
			const classDefBase = base + m.kbUn16(base + 4);
			const classesIncluded = newClassesIncluded();

			const setCount = m.kbUn16(base + 6);
			for (let setIndex: int64 = 0; setIndex < setCount; setIndex++) {
				const set = kbGetClassSequenceRuleSet(m, base, setIndex);
				if (set != 0) {
					const ruleCount = m.kbUn16(set);
					for (let ruleIndex: int64 = 0; ruleIndex < ruleCount; ruleIndex++) {
						const rule = kbGetClassSequenceRule(m, set, ruleIndex);
						row.includeClasses(classesIncluded, m, rule + 4, m.kbUn16(rule) - 1);
					}
				}
			}

			row.markMatrixClassDef(m, classDefBase, classesIncluded);
		},
		3 => {
			const coverageOffsets = base + 6;
			row.markMatrixCoverages(m, base, coverageOffsets + 2, m.kbUn16(base + 2) - 1);
			coverage = base + m.kbUn16(coverageOffsets);
		},
		_ => {
		},
	};
	return coverage;
}

function optionalClassDefinition(m: Span<uint8>, base: int64, offsetAt: int64): int64 {
	const offset = m.kbUn16(offsetAt);
	return offset != 0 ? base + offset : 0;
}

function bakeChainedRuleSets(this row: KbMatrixRow, m: Span<uint8>, base: int64): void {
	const ruleSetOffsets = base + 6;

	const setCount = m.kbUn16(base + 4);
	for (let setIndex: int64 = 0; setIndex < setCount; setIndex++) {
		const set = base + m.kbUn16(ruleSetOffsets + setIndex * 2);
		const ruleCount = m.kbUn16(set);
		for (let ruleIndex: int64 = 0; ruleIndex < ruleCount; ruleIndex++) {
			const rule = kbGetChainedClassSequenceRule(m, set, ruleIndex);
			const unpacked = kbUnpackChainedSequenceRule(m, rule, false);

			row.markMatrixGlyphIds(m, unpacked.backtrack, unpacked.backtrackCount as int64);
			row.markMatrixGlyphIds(m, unpacked.input, (unpacked.inputCount as int64) - 1);
			row.markMatrixGlyphIds(m, unpacked.lookahead, unpacked.lookaheadCount as int64);
		}
	}
}

function bakeChainedClassRuleSets(this row: KbMatrixRow, m: Span<uint8>, base: int64): void {
	const backtrackClassDefinition = optionalClassDefinition(m, base, base + 4);
	const inputClassDefinition = optionalClassDefinition(m, base, base + 6);
	const lookaheadClassDefinition = optionalClassDefinition(m, base, base + 8);

	const backtrackClassesIncluded = newClassesIncluded();
	const inputClassesIncluded = newClassesIncluded();
	const lookaheadClassesIncluded = newClassesIncluded();

	const setCount = m.kbUn16(base + 10);
	for (let setIndex: int64 = 0; setIndex < setCount; setIndex++) {
		const set = kbGetChainedClassSequenceRuleSet(m, base, setIndex);
		if (set != 0) {
			const ruleCount = m.kbUn16(set);
			for (let ruleIndex: int64 = 0; ruleIndex < ruleCount; ruleIndex++) {
				const rule = kbGetChainedSequenceRule(m, set, ruleIndex);
				const unpacked = kbUnpackChainedSequenceRule(m, rule, false);

				row.includeClasses(
					backtrackClassesIncluded,
					m,
					unpacked.backtrack,
					unpacked.backtrackCount as int64,
				);
				row.includeClasses(
					inputClassesIncluded,
					m,
					unpacked.input,
					(unpacked.inputCount as int64) - 1,
				);
				row.includeClasses(
					lookaheadClassesIncluded,
					m,
					unpacked.lookahead,
					unpacked.lookaheadCount as int64,
				);
			}
		}
	}

	row.markMatrixClassDef(m, backtrackClassDefinition, backtrackClassesIncluded);
	row.markMatrixClassDef(m, inputClassDefinition, inputClassesIncluded);
	row.markMatrixClassDef(m, lookaheadClassDefinition, lookaheadClassesIncluded);
}

function bakeChainedCoverages(this row: KbMatrixRow, m: Span<uint8>, base: int64): int64 {
	const unpacked = kbUnpackChainedSequenceContext3(m, base, false);
	const coverage = base + m.kbUn16(unpacked.inputCoverageOffsets);

	row.markMatrixCoverages(
		m,
		base,
		unpacked.backtrackCoverageOffsets,
		unpacked.backtrackCount as int64,
	);
	row.markMatrixCoverages(
		m,
		base,
		unpacked.inputCoverageOffsets + 2,
		(unpacked.inputCount as int64) - 1,
	);
	row.markMatrixCoverages(
		m,
		base,
		unpacked.lookaheadCoverageOffsets,
		unpacked.lookaheadCount as int64,
	);
	return coverage;
}

function bakeChainedSequenceContext(this row: KbMatrixRow, m: Span<uint8>, base: int64): int64 {
	let coverage: int64 = 0;
	match (m.kbU16(base)) {
		1 => {
			row.bakeChainedRuleSets(m, base);
		},
		2 => {
			row.bakeChainedClassRuleSets(m, base);
		},
		3 => {
			coverage = row.bakeChainedCoverages(m, base);
		},
		_ => {
		},
	};
	return coverage;
}

function bakeReverseChain(this row: KbMatrixRow, m: Span<uint8>, base: int64): void {
	const unpacked = kbUnpackReverseChainSubstitution(m, base, false);

	row.markMatrixCoverages(
		m,
		base,
		unpacked.backtrackCoverageOffsets,
		unpacked.backtrackCount as int64,
	);
	row.markMatrixCoverages(
		m,
		base,
		unpacked.lookaheadCoverageOffsets,
		unpacked.lookaheadCount as int64,
	);
}

struct KbLookupSubtable {
	type: int32;
	base: int64;
}

function resolveExtensions(
	m: Span<uint8>,
	inGpos: boolean,
	packed: KbLookupSubtable,
): KbLookupSubtable {
	const extensionType = inGpos ? 9 : 7;
	let subtable = packed;

	let extensionSteps: int64 = 0;
	while (subtable.type == extensionType) {
		const extension = subtable.base;
		subtable = {
			type: m.kbU16(extension + 2),
			base: extension + m.kbU32(extension + 4),
		};

		extensionSteps += 1;
		if (extensionSteps > (m.length as int64)) {
			throw kbBoundsFail("extension chain does not end", subtable.base);
		}
	}
	return subtable;
}

function bakeSubtable(
	this row: KbMatrixRow,
	m: Span<uint8>,
	inGpos: boolean,
	subtable: KbLookupSubtable,
): int64 {
	const lookupType = subtable.type;
	const base = subtable.base;
	let firstGlyphCoverage: int64 = 0;
	if (kbLookupBeginsWithCoverage(inGpos, lookupType, m.kbU16(base))) {
		firstGlyphCoverage = base + m.kbUn16(base + 2);
	}

	let contextCoverage: int64 = 0;
	if (lookupType == (inGpos ? 7 : 5)) {
		contextCoverage = row.bakeSequenceContext(m, base);
	} else if (lookupType == (inGpos ? 8 : 6)) {
		contextCoverage = row.bakeChainedSequenceContext(m, base);
	} else if (!inGpos && lookupType == 4) {
		row.bakeLigatures(m, base);
	} else if (!inGpos && lookupType == 8) {
		row.bakeReverseChain(m, base);
	}
	return contextCoverage != 0 ? contextCoverage : firstGlyphCoverage;
}

export function bakeMatrices(
	m: Span<uint8>,
	state: KbLoadFontState,
	bumpAfterTables: int64,
	budget: KbLoadBudget,
): void {
	const glyphCount = m.kbU32(KB_BLOB_HEADER_GLYPH_COUNT);

	const glyphLookupMatrix = kbAlign(bumpAfterTables, 4);
	const glyphLookupSubtableMatrix = kbAlign(
		glyphLookupMatrix + state.glyphLookupMatrixSizeInBytes,
		4,
	);
	const lookupSubtableIndexOffsets = kbAlign(
		glyphLookupSubtableMatrix + state.glyphLookupSubtableMatrixSizeInBytes,
		4,
	);

	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);

	let gposLookupIndexOffset: int64 = 0;
	let runningLookupIndex: int64 = 0;
	let runningSubtableIndex: int64 = 0;

	const tableIds: int32[2] = [KB_BLOB_TABLE_ID_GSUB, KB_BLOB_TABLE_ID_GPOS];
	for (const tableId of tableIds) {
		if (m.kbBlobTableLength(tableId) == 0) {
			continue;
		}
		const shapingTable = m.kbBlobTableOffset(tableId);
		const inGpos = tableId == KB_BLOB_TABLE_ID_GPOS;

		const lookupList = kbGetLookupList(m, shapingTable);
		const lookupCount = m.kbUn16(lookupList);
		for (let lookupIndex: int64 = 0; lookupIndex < lookupCount; lookupIndex++) {
			const packedLookup = kbGetLookup(m, lookupList, lookupIndex);
			const lookup = kbUnpackLookup(m, gdef, packedLookup);
			const lookupRow: KbMatrixRow = {
				budget,
				matrix: glyphLookupMatrix,
				row: runningLookupIndex,
				glyphCount,
			};

			m.kbSetU32(
				lookupSubtableIndexOffsets + runningLookupIndex * 4,
				runningSubtableIndex,
			);

			const subtableCount = lookup.subtableCount as int64;
			for (let subtableIndex: int64 = 0; subtableIndex < subtableCount; subtableIndex++) {
				const subtable = resolveExtensions(m, inGpos, {
					type: lookup.type,
					base: packedLookup + m.kbUn16(lookup.subtableOffsets + subtableIndex * 2),
				});
				const subtableRow: KbMatrixRow = {
					budget,
					matrix: glyphLookupSubtableMatrix,
					row: runningSubtableIndex,
					glyphCount,
				};

				const coverage = subtableRow.bakeSubtable(m, inGpos, subtable);
				lookupRow.markMatrixCoverage(m, coverage);
				subtableRow.markMatrixCoverage(m, coverage);

				runningSubtableIndex += 1;
			}

			runningLookupIndex += 1;
		}

		if (!inGpos) {
			gposLookupIndexOffset = runningLookupIndex;
		}
	}

	m.kbSetU32(KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET, gposLookupIndexOffset);
	m.kbSetU32(KB_BLOB_HEADER_GLYPH_LOOKUP_MATRIX_OFFSET, glyphLookupMatrix);
	m.kbSetU32(
		KB_BLOB_HEADER_GLYPH_LOOKUP_SUBTABLE_MATRIX_OFFSET,
		glyphLookupSubtableMatrix,
	);
	m.kbSetU32(
		KB_BLOB_HEADER_LOOKUP_SUBTABLE_INDEX_OFFSETS_OFFSET,
		lookupSubtableIndexOffsets,
	);
}
