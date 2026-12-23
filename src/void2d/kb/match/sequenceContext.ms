import {
	KbUnpackedLookup,
	kbGetClassSequenceRule,
	kbGetClassSequenceRuleSet,
	kbGetSequenceRule,
	kbGetSequenceRuleSet,
} from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KbSequenceLookupResult,
	MAX_SEQUENCE_ARRAY,
	arrayMatches,
	classDefinitionClass,
	pushChecked,
	emptyResult,
} from "./sequenceRules";
import { kbSkipGlyph, kbMatchCoverageSequence } from "./skip";

export function sequenceContext1(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	base: int64,
	coverIndex: int64,
	atGlyph: int32,
	skipFlags: uint32,
): KbSequenceLookupResult {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	let result = emptyResult(s, atGlyph);
	let inputGlyph = s.storage.glyphs[atGlyph].next;
	let inputGlyphsTraversed: int32 = 1;

	const set = kbGetSequenceRuleSet(m, base, coverIndex);
	if (set != 0) {
		const ids: int32[] = [];
		const inputGlyphOffsets: int32[] = [];
		const inputGlyphs: int32[] = [];

		const ruleCount = m.kbU16(set);
		for (let ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
			const rule = kbGetSequenceRule(m, set, ruleIndex);
			const glyphCount = m.kbU16(rule);
			const sequenceLookupCount = m.kbU16(rule + 2);
			const inputSequence = rule + 4;
			if (glyphCount == 0) {
				throw kbBoundsFail("sequence rule with no glyphs", rule);
			}
			if (glyphCount > MAX_SEQUENCE_ARRAY) {
				throw kbBoundsFail("sequence rule needs more than 64 glyphs", rule);
			}

			while (inputGlyph != KB_GLYPH_SENTINEL && ids.length + 1 < glyphCount) {
				if (!kbSkipGlyph(s, inputGlyph, lookup, skipFlags)) {
					pushChecked(inputGlyphOffsets, inputGlyphsTraversed & 0xFFFF);
					pushChecked(inputGlyphs, inputGlyph);
					pushChecked(ids, s.storage.glyphs[inputGlyph].id as int32);
				}

				inputGlyph = s.storage.glyphs[inputGlyph].next;
				inputGlyphsTraversed += 1;
			}

			if (
				ids.length + 1 >= glyphCount &&
				arrayMatches(m, ids, 0, inputSequence, glyphCount - 1)
			) {
				result.records = inputSequence + (glyphCount - 1) * 2;
				result.recordCount = sequenceLookupCount;
				result.inputSequenceCountIncludingSkippedGlyphs = 1;
				if (glyphCount > 1) {
					result.inputSequenceCountIncludingSkippedGlyphs =
						inputGlyphOffsets[glyphCount - 2] + 1;
					result.onePastLastGlyphMatched =
						s.storage.glyphs[inputGlyphs[glyphCount - 2]].next;
				}
				result.matched = true;
				break;
			}
		}
	}
	return result;
}

export function sequenceContext2(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	base: int64,
	atGlyph: int32,
	skipFlags: uint32,
): KbSequenceLookupResult {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	let result = emptyResult(s, atGlyph);
	let inputGlyph = s.storage.glyphs[atGlyph].next;
	let inputGlyphsTraversed: int32 = 1;

	const classDefinitionBase = base + m.kbU16(base + 4);
	const inputClasses: int32[] = [];
	const inputOffsets: int32[] = [];
	const inputGlyphs: int32[] = [];

	const currentGlyphClass = classDefinitionClass(
		m,
		classDefinitionBase,
		s.storage.glyphs[atGlyph].id as int32,
	);
	const set = kbGetClassSequenceRuleSet(m, base, currentGlyphClass);

	if (set != 0) {
		const ruleCount = m.kbU16(set);
		for (let ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
			const rule = kbGetClassSequenceRule(m, set, ruleIndex);
			const glyphCount = m.kbU16(rule);
			const sequenceLookupCount = m.kbU16(rule + 2);
			const inputSequence = rule + 4;
			if (glyphCount == 0) {
				throw kbBoundsFail("class sequence rule with no glyphs", rule);
			}
			if (glyphCount > MAX_SEQUENCE_ARRAY) {
				throw kbBoundsFail(
					"class sequence rule needs more than 64 glyphs",
					rule,
				);
			}

			while (
				inputGlyph != KB_GLYPH_SENTINEL && inputClasses.length + 1 < glyphCount
			) {
				if (!kbSkipGlyph(s, inputGlyph, lookup, skipFlags)) {
					pushChecked(inputOffsets, inputGlyphsTraversed & 0xFFFF);
					pushChecked(inputGlyphs, inputGlyph);
					pushChecked(
						inputClasses,
						classDefinitionClass(
							m,
							classDefinitionBase,
							s.storage.glyphs[inputGlyph].id as int32,
						),
					);
				}

				inputGlyph = s.storage.glyphs[inputGlyph].next;
				inputGlyphsTraversed += 1;
			}

			if (
				inputClasses.length + 1 >= glyphCount &&
				arrayMatches(m, inputClasses, 0, inputSequence, glyphCount - 1)
			) {
				result.records = inputSequence + (glyphCount - 1) * 2;
				result.recordCount = sequenceLookupCount;
				result.inputSequenceCountIncludingSkippedGlyphs = 1;
				if (glyphCount > 1) {
					result.inputSequenceCountIncludingSkippedGlyphs =
						inputOffsets[glyphCount - 2] + 1;
					result.onePastLastGlyphMatched =
						s.storage.glyphs[inputGlyphs[glyphCount - 2]].next;
				}
				result.matched = true;
				break;
			}
		}
	}
	return result;
}

export function sequenceContext3(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	base: int64,
	atGlyph: int32,
	skipFlags: uint32,
): KbSequenceLookupResult {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	let result = emptyResult(s, atGlyph);
	const glyphCount = m.kbU16(base + 2);
	const coverageOffsets = base + 6;

	const inputMatch = kbMatchCoverageSequence(
		s,
		lookup,
		skipFlags,
		base,
		coverageOffsets,
		glyphCount,
		atGlyph,
		false,
	);

	if (inputMatch.matchCount == glyphCount) {
		result.records = coverageOffsets + (glyphCount as int64) * 2;
		result.recordCount = m.kbU16(base + 4);
		result.inputSequenceCountIncludingSkippedGlyphs =
			inputMatch.matchOrSkipCount;
		result.onePastLastGlyphMatched = inputMatch.onePastMatchGlyph;
		result.matched = true;
	}
	return result;
}
