import {
	kbGetClassSequenceRuleSet,
	kbGetSequenceRule,
	kbGetSequenceRuleSet,
} from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KbSequenceLookupResult,
	KbSequenceQuery,
	MAX_SEQUENCE_ARRAY,
	acceptNamedRule,
	acceptRule,
	arrayMatches,
	comparedValue,
	emptyResult,
	matchNamedSequence,
	nextScanned,
	pushChecked,
	scanFrom,
} from "./sequenceRules";
import { kbMatchCoverageSequence } from "./skip";

function matchRuleSet(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
	set: int64,
	classDefinition: int64 | null,
): KbSequenceLookupResult {
	let result = emptyResult(s, query.atGlyph);
	if (set == 0) {
		return result;
	}

	let scan = scanFrom(s, query.atGlyph, false);
	const values: int32[] = [];
	const ruleCount = m.kbU16(set);
	for (let ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
		const rule = kbGetSequenceRule(m, set, ruleIndex);
		const glyphCount = m.kbU16(rule);
		const inputSequence = rule + 4;
		const records = inputSequence + (glyphCount - 1) * 2;
		if (glyphCount == 0) {
			throw kbBoundsFail("sequence rule with no glyphs", rule);
		}
		if (glyphCount > MAX_SEQUENCE_ARRAY) {
			throw kbBoundsFail("sequence rule needs more than 64 glyphs", rule);
		}

		while (values.length + 1 < glyphCount) {
			const glyph = scan.nextScanned(s, query);
			if (glyph == KB_GLYPH_SENTINEL) {
				break;
			}
			pushChecked(values, comparedValue(s, m, glyph, classDefinition));
		}

		if (
			values.length + 1 >= glyphCount &&
			arrayMatches(m, values, 0, inputSequence, glyphCount - 1)
		) {
			result.acceptRule(s, scan, glyphCount, records, m.kbU16(rule + 2));
			break;
		}
		if (scan.skippedMatchable) {
			const input = matchNamedSequence(s, m, query, inputSequence, glyphCount - 1,
				classDefinition, s.storage.glyphs[query.atGlyph].next, false);
			if (input.matchCount == glyphCount - 1) {
				result.acceptNamedRule(input, records, m.kbU16(rule + 2));
				break;
			}
		}
	}
	return result;
}

export function sequenceContext1(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
): KbSequenceLookupResult {
	return matchRuleSet(s, m, query, kbGetSequenceRuleSet(m, query.base, query.coverIndex), null);
}

export function sequenceContext2(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
): KbSequenceLookupResult {
	const classDefinition = query.base + m.kbU16(query.base + 4);
	const currentGlyphClass = comparedValue(s, m, query.atGlyph, classDefinition);
	const set = kbGetClassSequenceRuleSet(m, query.base, currentGlyphClass);
	return matchRuleSet(s, m, query, set, classDefinition);
}

export function sequenceContext3(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
): KbSequenceLookupResult {
	let result = emptyResult(s, query.atGlyph);
	const glyphCount = m.kbU16(query.base + 2);
	const coverageOffsets = query.base + 6;

	const inputMatch = kbMatchCoverageSequence(
		s,
		query.lookup,
		query.skipFlags,
		query.base,
		coverageOffsets,
		glyphCount,
		query.atGlyph,
		false,
	);

	if (inputMatch.matchCount == glyphCount) {
		result.records = coverageOffsets + (glyphCount as int64) * 2;
		result.recordCount = m.kbU16(query.base + 4);
		result.inputSequenceCountIncludingSkippedGlyphs = inputMatch.matchOrSkipCount;
		result.onePastLastGlyphMatched = inputMatch.onePastMatchGlyph;
		result.matched = true;
	}
	return result;
}
