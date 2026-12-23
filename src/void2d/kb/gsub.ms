import {
	KbUnpackedLookup,
	kbCoverGlyph,
	kbGetAlternateSet,
	kbGetLookup,
	kbLookupBeginsWithCoverage,
	kbUnpackLookup,
	kbUnpackReverseChainSubstitution,
} from "./access";
import {
	KB_BLOB_TABLE_ID_GDEF,
	kbBlobTableData,
	kbBoundsFail,
	kbS16,
	kbU16,
	kbU32,
} from "./blob";
import { KB_GLYPH_SENTINEL } from "./glyph";
import {
	kbDoSequenceLookup,
	kbGlyphPassesLookupFilter,
	kbMatchCoverageSequence,
	kbSkipFlagsGsubRegular,
	kbSkipFlagsGsubSequence,
	kbSkipGlyph,
} from "./match";
import {
	KbScratch,
	kbGlyphIncludedInLookupSubtable,
	kbSetLookupOnePastLastGlyph,
} from "./scratch";
import {
	KB_GLYPH_FLAG_GENERATED_BY_GSUB,
	KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION,
} from "./shapeTables";
import { substituteLigature } from "./gsub/ligature";
import { substituteMultiple } from "./gsub/multiple";
import { KbGsubStep, mutateCurrent } from "./gsub/step";

const SUBTABLE_DONE: int32 = 0xFFFE;

function unhandledSingleSubstitutionFormat(format: int32, subtable: int64): int32 {
	throw kbBoundsFail(`unhandled single substitution format ${format}`, subtable);
}

function substituteSingle(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): void {
	step.result |= KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION;
	if (step.checkOnly) {
		return;
	}
	const subtable = step.subtable;
	const format = m.kbU16(subtable);
	const id = s.storage.glyphs[step.currentGlyph].id as int32;
	const newId: int32 = match (format) {
		1 => (id + m.kbS16(subtable + 4)) & 0xFFFF,
		2 => m.kbU16(subtable + 6 + step.coverIndex * 2),
		_ => unhandledSingleSubstitutionFormat(format, subtable),
	};
	step.mutateCurrent(s, newId, 0);
}

function substituteAlternate(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): void {
	step.result |= KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION;
	if (step.checkOnly) {
		return;
	}
	const set = kbGetAlternateSet(m, step.subtable, step.coverIndex);
	let alternateIndex = step.featureValue - 1;
	if (alternateIndex < 0 || alternateIndex >= m.kbU16(set)) {
		alternateIndex = 0;
	}
	step.mutateCurrent(s, m.kbU16(set + 2 + (alternateIndex as int64) * 2), 0);
}

function substituteReverseChain(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): void {
	const unpacked = kbUnpackReverseChainSubstitution(m, step.subtable, false);
	if (step.coverIndex >= (unpacked.glyphCount as int64)) {
		return;
	}
	const glyphs = s.storage.glyphs;
	const backtrackMatch = kbMatchCoverageSequence(
		s,
		step.lookup,
		step.regularSkipFlags,
		step.subtable,
		unpacked.backtrackCoverageOffsets,
		unpacked.backtrackCount,
		glyphs[step.currentGlyph].prev,
		true,
	);
	const lookaheadMatch = kbMatchCoverageSequence(
		s,
		step.lookup,
		step.regularSkipFlags,
		step.subtable,
		unpacked.lookaheadCoverageOffsets,
		unpacked.lookaheadCount,
		glyphs[step.currentGlyph].next,
		false,
	);
	if (
		backtrackMatch.matchCount == unpacked.backtrackCount &&
		lookaheadMatch.matchCount == unpacked.lookaheadCount
	) {
		step.result |= KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION;
		step.mutateCurrent(s, m.kbU16(unpacked.substituteGlyphIds + step.coverIndex * 2), 0);
	}
}

function openNestedLookups(this ref step: KbGsubStep, s: KbScratch): void {
	const found = kbDoSequenceLookup(
		s,
		step.lookup,
		step.subtable,
		step.coverIndex,
		step.currentGlyph,
		step.sequenceSkipFlags,
	);
	if (!found.matched) {
		return;
	}
	s.frames[step.frameIndex].records = found.records;
	s.frames[step.frameIndex].recordCount = found.recordCount;
	s.frames[step.frameIndex].recordIndex = 0;
	s.frames[step.frameIndex].subtableIndex = SUBTABLE_DONE;

	step.onePastLastGlyphOffset = found.inputSequenceCountIncludingSkippedGlyphs as int64;
	step.onePastLastGlyph = found.onePastLastGlyphMatched;
}

function coversCurrentGlyph(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const frame = s.frames[step.frameIndex];
	if (
		!kbGlyphIncludedInLookupSubtable(
			s,
			false,
			frame.lookupIndex as int64,
			frame.subtableIndex as int64,
			step.currentGlyph,
		) ||
		!kbGlyphPassesLookupFilter(s, step.currentGlyph, step.lookup)
	) {
		return false;
	}
	step.coverIndex = 0;
	if (!kbLookupBeginsWithCoverage(false, step.lookup.type, m.kbU16(step.subtable))) {
		return true;
	}
	const cover = kbCoverGlyph(
		m,
		step.subtable + m.kbU16(step.subtable + 2),
		s.storage.glyphs[step.currentGlyph].id as int32,
	);
	step.coverIndex = cover.index;
	return cover.valid;
}

function applySubtable(this ref step: KbGsubStep, s: KbScratch, m: Readonly<Span<uint8>>): void {
	step.onePastLastGlyphOffset = 1;
	step.onePastLastGlyph = s.storage.glyphs[step.currentGlyph].next;

	match (step.lookup.type) {
		5 | 6 => {
			step.openNestedLookups(s);
		},
		1 => {
			step.substituteSingle(s, m);
		},
		2 => {
			step.substituteMultiple(s, m);
		},
		3 => {
			step.substituteAlternate(s, m);
		},
		4 => {
			step.substituteLigature(s, m);
		},
		8 => {
			step.substituteReverseChain(s, m);
		},
		_ => {
			throw kbBoundsFail(`unhandled gsub lookup type ${step.lookup.type}`, step.subtable);
		},
	};

	if ((step.result & KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION) != 0) {
		s.frames[step.frameIndex].subtableIndex = SUBTABLE_DONE;
	}
	kbSetLookupOnePastLastGlyph(
		s,
		(s.frames[step.frameIndex].startIndex as int64) + step.onePastLastGlyphOffset,
		step.onePastLastGlyph,
	);
}

function pushNextRecord(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	lookup: KbUnpackedLookup,
	frameIndex: int32,
): void {
	const glyphs = s.storage.glyphs;
	const sequenceRecord =
		s.frames[frameIndex].records + (s.frames[frameIndex].recordIndex as int64) * 4;
	s.frames[frameIndex].recordIndex += 1;
	if (s.frameCount >= 32) {
		return;
	}

	let newFrame = s.frames[frameIndex];
	newFrame.lookupIndex = m.kbU16(sequenceRecord + 2);
	newFrame.subtableIndex = 0;
	newFrame.records = 0;
	newFrame.recordCount = 0;
	newFrame.recordIndex = 0;

	const sequenceIndex = m.kbU16(sequenceRecord);
	if (sequenceIndex != 0) {
		let sequenceInputIndex = 0;
		let filterGlyph = glyphs[s.frames[frameIndex].inputGlyph].next;
		while (filterGlyph != KB_GLYPH_SENTINEL) {
			if (!kbSkipGlyph(s, filterGlyph, lookup, 0)) {
				sequenceInputIndex += 1;

				if (sequenceInputIndex == sequenceIndex) {
					newFrame.inputGlyph = filterGlyph;
					break;
				}
			}

			newFrame.startIndex += 1;
			filterGlyph = glyphs[filterGlyph].next;
		}
	}

	s.frames[s.frameCount] = newFrame;
	s.frameCount += 1;
}

function substitution(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	lookupList: int64,
	sequentialLookupIndex: int32,
	featureValue: int32,
	checkOnly: boolean,
	requestedSkipFlags: uint32,
	generatedGlyphFlags: uint32,
): uint32 {
	const frameIndex = s.frameCount - 1;
	const packedLookup = kbGetLookup(m, lookupList, s.frames[frameIndex].lookupIndex);
	const lookup = kbUnpackLookup(m, m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF), packedLookup);
	let step: KbGsubStep = {
		lookup,
		subtable: 0,
		coverIndex: 0,
		frameIndex,
		currentGlyph: s.frames[frameIndex].inputGlyph,
		sequentialLookupIndex,
		featureValue,
		checkOnly,
		regularSkipFlags: kbSkipFlagsGsubRegular(requestedSkipFlags),
		sequenceSkipFlags: kbSkipFlagsGsubSequence(requestedSkipFlags),
		generatedGlyphFlags: generatedGlyphFlags | KB_GLYPH_FLAG_GENERATED_BY_GSUB,
		result: 0,
		onePastLastGlyphOffset: 1,
		onePastLastGlyph: 0,
	};

	while (s.frames[frameIndex].subtableIndex < lookup.subtableCount) {
		const subtableIndex = s.frames[frameIndex].subtableIndex as int64;
		step.subtable = packedLookup + m.kbU16(lookup.subtableOffsets + subtableIndex * 2);
		step.lookup.type = lookup.type;
		while (step.lookup.type == 7) {
			step.lookup.type = m.kbU16(step.subtable + 2);
			step.subtable += m.kbU32(step.subtable + 4);
		}

		if (step.coversCurrentGlyph(s, m)) {
			step.applySubtable(s, m);
		}
		s.frames[frameIndex].subtableIndex += 1;
	}

	if (s.frames[frameIndex].recordIndex < s.frames[frameIndex].recordCount) {
		pushNextRecord(s, m, step.lookup, frameIndex);
	}
	if (frameIndex == s.frameCount - 1) {
		s.frameCount -= 1;
	}
	return step.result;
}

export function kbDoSubstitution(
	s: KbScratch,
	lookupList: int64,
	sequentialLookupIndex: int32,
	featureValue: int32,
	checkOnly: boolean,
	requestedSkipFlags: uint32,
	generatedGlyphFlags: uint32,
): uint32 {
	return substitution(
		s,
		s.font.blob,
		lookupList,
		sequentialLookupIndex,
		featureValue,
		checkOnly,
		requestedSkipFlags,
		generatedGlyphFlags,
	);
}
