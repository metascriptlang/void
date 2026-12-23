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
import { KbLoadFontState } from "./loadFont";
import {
	KB_CLASSES_INCLUDED_WORDS,
	markMatrixCoverage,
	markMatrixClassDef,
	markMatrixGlyphIds,
	markMatrixCoverages,
	includeClasses,
} from "./matrixRow";

function bakeSequenceContext(
	m: Span<uint8>,
	base: int64,
	subtableMatrix: int64,
	runningSubtableIndex: int64,
	glyphCount: int64,
): int64 {
	let coverage: int64 = 0;
	match (m.kbU16(base)) {
		1 => {
			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 4); setIndex++) {
				const set = kbGetSequenceRuleSet(m, base, setIndex);

				if (set != 0) {
					for (let ruleIndex: int64 = 0; ruleIndex <
					m.kbUn16(set); ruleIndex++) {
						const rule = kbGetSequenceRule(m, set, ruleIndex);

						markMatrixGlyphIds(
							m,
							subtableMatrix,
							runningSubtableIndex,
							glyphCount,
							rule + 4,
							m.kbUn16(rule) - 1,
						);
					}
				}
			}
		},
		2 => {
			const classDefBase = base + m.kbUn16(base + 4);

			const classesIncluded: int32[] = new Array<int32>(
				KB_CLASSES_INCLUDED_WORDS,
			);

			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 6); setIndex++) {
				const set = kbGetClassSequenceRuleSet(m, base, setIndex);
				if (set != 0) {
					for (let ruleIndex: int64 = 0; ruleIndex <
					m.kbUn16(set); ruleIndex++) {
						const rule = kbGetClassSequenceRule(m, set, ruleIndex);
						includeClasses(classesIncluded, m, rule + 4, m.kbUn16(rule) - 1);
					}
				}
			}

			markMatrixClassDef(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				classDefBase,
				classesIncluded,
			);
		},
		3 => {
			const coverageOffsets = base + 6;

			markMatrixCoverages(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				base,
				coverageOffsets + 2,
				m.kbUn16(base + 2) - 1,
			);

			coverage = base + m.kbUn16(coverageOffsets);
		},
		_ => {
		},
	};
	return coverage;
}

function bakeChainedSequenceContext(
	m: Span<uint8>,
	base: int64,
	subtableMatrix: int64,
	runningSubtableIndex: int64,
	glyphCount: int64,
): int64 {
	let coverage: int64 = 0;
	match (m.kbU16(base)) {
		1 => {
			const ruleSetOffsets = base + 6;

			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 4); setIndex++) {
				const set = base + m.kbUn16(ruleSetOffsets + setIndex * 2);
				for (let ruleIndex: int64 = 0; ruleIndex < m.kbUn16(set); ruleIndex++) {
					const rule = kbGetChainedClassSequenceRule(m, set, ruleIndex);
					const unpacked = kbUnpackChainedSequenceRule(m, rule, false);

					markMatrixGlyphIds(
						m,
						subtableMatrix,
						runningSubtableIndex,
						glyphCount,
						unpacked.backtrack,
						unpacked.backtrackCount as int64,
					);
					markMatrixGlyphIds(
						m,
						subtableMatrix,
						runningSubtableIndex,
						glyphCount,
						unpacked.input,
						(unpacked.inputCount as int64) - 1,
					);
					markMatrixGlyphIds(
						m,
						subtableMatrix,
						runningSubtableIndex,
						glyphCount,
						unpacked.lookahead,
						unpacked.lookaheadCount as int64,
					);
				}
			}
		},
		2 => {
			const backtrackClassDefOffset = m.kbUn16(base + 4);
			const inputClassDefOffset = m.kbUn16(base + 6);
			const lookaheadClassDefOffset = m.kbUn16(base + 8);
			let backtrackClassDefinition: int64 = 0;
			if (backtrackClassDefOffset != 0) {
				backtrackClassDefinition = base + backtrackClassDefOffset;
			}
			let inputClassDefinition: int64 = 0;
			if (inputClassDefOffset != 0) {
				inputClassDefinition = base + inputClassDefOffset;
			}
			let lookaheadClassDefinition: int64 = 0;
			if (lookaheadClassDefOffset != 0) {
				lookaheadClassDefinition = base + lookaheadClassDefOffset;
			}

			const backtrackClassesIncluded: int32[] = new Array<int32>(
				KB_CLASSES_INCLUDED_WORDS,
			);
			const inputClassesIncluded: int32[] = new Array<int32>(
				KB_CLASSES_INCLUDED_WORDS,
			);
			const lookaheadClassesIncluded: int32[] = new Array<int32>(
				KB_CLASSES_INCLUDED_WORDS,
			);

			for (let setIndex: int64 = 0; setIndex <
			m.kbUn16(base + 10); setIndex++) {
				const set = kbGetChainedClassSequenceRuleSet(m, base, setIndex);
				if (set != 0) {
					for (let ruleIndex: int64 = 0; ruleIndex <
					m.kbUn16(set); ruleIndex++) {
						const rule = kbGetChainedSequenceRule(m, set, ruleIndex);
						const unpacked = kbUnpackChainedSequenceRule(m, rule, false);

						includeClasses(
							backtrackClassesIncluded,
							m,
							unpacked.backtrack,
							unpacked.backtrackCount as int64,
						);
						includeClasses(
							inputClassesIncluded,
							m,
							unpacked.input,
							(unpacked.inputCount as int64) - 1,
						);
						includeClasses(
							lookaheadClassesIncluded,
							m,
							unpacked.lookahead,
							unpacked.lookaheadCount as int64,
						);
					}
				}
			}

			markMatrixClassDef(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				backtrackClassDefinition,
				backtrackClassesIncluded,
			);
			markMatrixClassDef(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				inputClassDefinition,
				inputClassesIncluded,
			);
			markMatrixClassDef(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				lookaheadClassDefinition,
				lookaheadClassesIncluded,
			);
		},
		3 => {
			const unpacked = kbUnpackChainedSequenceContext3(m, base, false);

			coverage = base + m.kbUn16(unpacked.inputCoverageOffsets);

			markMatrixCoverages(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				base,
				unpacked.backtrackCoverageOffsets,
				unpacked.backtrackCount as int64,
			);
			markMatrixCoverages(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				base,
				unpacked.inputCoverageOffsets + 2,
				(unpacked.inputCount as int64) - 1,
			);
			markMatrixCoverages(
				m,
				subtableMatrix,
				runningSubtableIndex,
				glyphCount,
				base,
				unpacked.lookaheadCoverageOffsets,
				unpacked.lookaheadCount as int64,
			);
		},
		_ => {
		},
	};
	return coverage;
}

export function bakeMatrices(
	m: Span<uint8>,
	state: KbLoadFontState,
	bumpAfterTables: int64,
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

	const tableIds: int32[] = [KB_BLOB_TABLE_ID_GSUB, KB_BLOB_TABLE_ID_GPOS];
	for (let tableIdIndex = 0; tableIdIndex < 2; tableIdIndex++) {
		const tableId = tableIds[tableIdIndex];

		if (m.kbBlobTableLength(tableId) != 0) {
			const shapingTable = m.kbBlobTableOffset(tableId);
			const inGpos = tableId == KB_BLOB_TABLE_ID_GPOS;

			const lookupList = kbGetLookupList(m, shapingTable);
			for (let lookupIndex: int64 = 0; lookupIndex <
			m.kbUn16(lookupList); lookupIndex++) {
				const packedLookup = kbGetLookup(m, lookupList, lookupIndex);
				const lookup = kbUnpackLookup(m, gdef, packedLookup);

				m.kbSetU32(
					lookupSubtableIndexOffsets + runningLookupIndex * 4,
					runningSubtableIndex,
				);

				for (let subtableIndex: int64 = 0; subtableIndex <
				(lookup.subtableCount as int64); subtableIndex++) {
					let lookupType = lookup.type;
					let base =
						packedLookup + m.kbUn16(lookup.subtableOffsets + subtableIndex * 2);

					let extensionSteps: int64 = 0;
					while ((!inGpos && lookupType == 7) || (inGpos && lookupType == 9)) {
						const extension = base;

						lookupType = m.kbU16(extension + 2);
						base = extension + m.kbU32(extension + 4);

						extensionSteps += 1;
						if (extensionSteps > (m.length as int64)) {
							throw kbBoundsFail("extension chain does not end", base);
						}
					}

					let coverage: int64 = 0;

					if (kbLookupBeginsWithCoverage(inGpos, lookupType, m.kbU16(base))) {
						coverage = base + m.kbUn16(base + 2);
					}

					if (!inGpos && lookupType == 4) {
						for (let setIndex: int64 = 0; setIndex <
						m.kbUn16(base + 4); setIndex++) {
							const set = kbGetLigatureSet(m, base, setIndex);
							for (let ligatureIndex: int64 = 0; ligatureIndex <
							m.kbUn16(set); ligatureIndex++) {
								const ligature = kbGetLigature(m, set, ligatureIndex);
								markMatrixGlyphIds(
									m,
									glyphLookupSubtableMatrix,
									runningSubtableIndex,
									glyphCount,
									ligature + 4,
									m.kbUn16(ligature + 2) - 1,
								);
							}
						}
					} else if (
						(!inGpos && lookupType == 5) || (inGpos && lookupType == 7)
					) {
						const contextCoverage = bakeSequenceContext(
							m,
							base,
							glyphLookupSubtableMatrix,
							runningSubtableIndex,
							glyphCount,
						);
						if (contextCoverage != 0) {
							coverage = contextCoverage;
						}
					} else if (
						(!inGpos && lookupType == 6) || (inGpos && lookupType == 8)
					) {
						const contextCoverage = bakeChainedSequenceContext(
							m,
							base,
							glyphLookupSubtableMatrix,
							runningSubtableIndex,
							glyphCount,
						);
						if (contextCoverage != 0) {
							coverage = contextCoverage;
						}
					} else if (!inGpos && lookupType == 8) {
						const unpacked = kbUnpackReverseChainSubstitution(m, base, false);

						markMatrixCoverages(
							m,
							glyphLookupSubtableMatrix,
							runningSubtableIndex,
							glyphCount,
							base,
							unpacked.backtrackCoverageOffsets,
							unpacked.backtrackCount as int64,
						);
						markMatrixCoverages(
							m,
							glyphLookupSubtableMatrix,
							runningSubtableIndex,
							glyphCount,
							base,
							unpacked.lookaheadCoverageOffsets,
							unpacked.lookaheadCount as int64,
						);
					}

					markMatrixCoverage(
						m,
						glyphLookupMatrix,
						runningLookupIndex,
						glyphCount,
						coverage,
					);
					markMatrixCoverage(
						m,
						glyphLookupSubtableMatrix,
						runningSubtableIndex,
						glyphCount,
						coverage,
					);

					runningSubtableIndex += 1;
				}

				runningLookupIndex += 1;
			}

			if (!inGpos) {
				gposLookupIndexOffset = runningLookupIndex;
			}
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
