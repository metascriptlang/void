import {
	KbUnpackedChainedSequenceRule,
	kbCoverGlyph,
	kbGetChainedClassSequenceRuleSet,
	kbGetChainedSequenceRule,
	kbGetChainedSequenceRuleSet,
	kbUnpackChainedSequenceContext3,
	kbUnpackChainedSequenceRule,
} from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KbSequenceLookupResult,
	KbSequenceQuery,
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
import { KbSequenceMatch, kbMatchCoverageSequence } from "./skip";

struct KbChainedClassDefinitions {
	backtrack: int64 | null;
	input: int64 | null;
	lookahead: int64 | null;
}

function matchNamedChain(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
	rule: Readonly<KbUnpackedChainedSequenceRule>,
	classes: Readonly<KbChainedClassDefinitions>,
): KbSequenceMatch | null {
	const at = s.storage.glyphs[query.atGlyph];
	const inputCount = rule.inputCount - 1;
	const backtrack = matchNamedSequence(
		s, m, query, rule.backtrack, rule.backtrackCount, classes.backtrack, at.prev, true,
	);
	const input = matchNamedSequence(
		s, m, query, rule.input, inputCount, classes.input, at.next, false,
	);
	const lookahead = matchNamedSequence(
		s, m, query, rule.lookahead, rule.lookaheadCount,
		classes.lookahead ?? classes.input, input.onePastMatchGlyph, false,
	);
	const matched =
		backtrack.matchCount == rule.backtrackCount &&
		input.matchCount == inputCount &&
		lookahead.matchCount == rule.lookaheadCount;
	return matched ? input : null;
}

function matchChainedRuleSet(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
	set: int64,
	classes: Readonly<KbChainedClassDefinitions>,
): KbSequenceLookupResult {
	let result = emptyResult(s, query.atGlyph);
	if (set == 0) {
		return result;
	}

	let scan = scanFrom(s, query.atGlyph, false);
	let backtrackScan = scanFrom(s, query.atGlyph, true);
	const backtrackValues: int32[] = [];
	const inputValues: int32[] = [];
	const lookaheadValues: int32[] = [];

	const ruleCount = m.kbU16(set);
	for (let ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
		const rule = kbGetChainedSequenceRule(m, set, ruleIndex);
		const unpacked = kbUnpackChainedSequenceRule(m, rule, false);
		if (unpacked.inputCount == 0) {
			throw kbBoundsFail("chained rule with no input glyph", rule);
		}

		while (backtrackValues.length < unpacked.backtrackCount) {
			const backtrackGlyph = backtrackScan.nextScanned(s, query);
			if (backtrackGlyph == KB_GLYPH_SENTINEL) {
				break;
			}
			pushChecked(
				backtrackValues,
				comparedValue(s, m, backtrackGlyph, classes.backtrack),
			);
		}

		const lookaheadFrom = unpacked.inputCount - 1;
		const inputCountRequired = lookaheadFrom + unpacked.lookaheadCount;
		while (inputValues.length < inputCountRequired) {
			const glyph = scan.nextScanned(s, query);
			if (glyph == KB_GLYPH_SENTINEL) {
				break;
			}
			pushChecked(inputValues, comparedValue(s, m, glyph, classes.input));
			if (classes.lookahead != null) {
				pushChecked(lookaheadValues, comparedValue(s, m, glyph, classes.lookahead));
			}
		}

		if (
			backtrackValues.length >= unpacked.backtrackCount &&
			inputValues.length >= inputCountRequired &&
			arrayMatches(m, backtrackValues, 0, unpacked.backtrack, unpacked.backtrackCount) &&
			arrayMatches(m, inputValues, 0, unpacked.input, lookaheadFrom) &&
			arrayMatches(
				m,
				classes.lookahead == null ? inputValues : lookaheadValues,
				lookaheadFrom,
				unpacked.lookahead,
				unpacked.lookaheadCount,
			)
		) {
			result.acceptRule(
				s,
				scan,
				unpacked.inputCount,
				unpacked.records,
				unpacked.recordCount,
			);
			break;
		}
		if (scan.skippedMatchable || backtrackScan.skippedMatchable) {
			const input = matchNamedChain(s, m, query, unpacked, classes);
			if (input != null) {
				result.acceptNamedRule(input, unpacked.records, unpacked.recordCount);
				break;
			}
		}
	}
	return result;
}

export function chainedSequenceContext1(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
): KbSequenceLookupResult {
	return matchChainedRuleSet(
		s,
		m,
		query,
		kbGetChainedSequenceRuleSet(m, query.base, query.coverIndex),
		{ backtrack: null, input: null, lookahead: null },
	);
}

function classDefinitionAt(m: Readonly<Span<uint8>>, base: int64, field: int64): int64 {
	const offset = m.kbU16(base + field);
	return offset != 0 ? base + offset : 0;
}

export function chainedSequenceContext2(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
): KbSequenceLookupResult {
	const base = query.base;
	const input = classDefinitionAt(m, base, 6);
	const lookahead = classDefinitionAt(m, base, 8);
	const currentGlyphClass = comparedValue(s, m, query.atGlyph, input);
	const set =
		currentGlyphClass < m.kbU16(base + 10)
			? kbGetChainedClassSequenceRuleSet(m, base, currentGlyphClass)
			: 0;
	return matchChainedRuleSet(s, m, query, set, {
		backtrack: classDefinitionAt(m, base, 4),
		input,
		lookahead: lookahead == 0 || lookahead == input ? null : lookahead,
	});
}

export function chainedSequenceContext3(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
): KbSequenceLookupResult {
	const base = query.base;
	const atGlyph = query.atGlyph;
	let result = emptyResult(s, atGlyph);
	const inputGlyph = s.storage.glyphs[atGlyph].next;
	const backtrackGlyph = s.storage.glyphs[atGlyph].prev;

	const unpacked = kbUnpackChainedSequenceContext3(m, base, false);
	if (unpacked.inputCount == 0) {
		throw kbBoundsFail("chained coverage context with no input coverage", base);
	}

	const currentCoverage = base + m.kbU16(unpacked.inputCoverageOffsets);
	const currentCover = kbCoverGlyph(
		m,
		currentCoverage,
		s.storage.glyphs[atGlyph].id as int32,
	);

	if (currentCover.valid) {
		const backtrackMatch = kbMatchCoverageSequence(
			s,
			query.lookup,
			query.skipFlags,
			base,
			unpacked.backtrackCoverageOffsets,
			unpacked.backtrackCount,
			backtrackGlyph,
			true,
		);
		const inputMatch = kbMatchCoverageSequence(
			s,
			query.lookup,
			query.skipFlags,
			base,
			unpacked.inputCoverageOffsets + 2,
			unpacked.inputCount - 1,
			inputGlyph,
			false,
		);
		const matchingInputGlyphCount = 1 + inputMatch.matchCount;
		const matchedOrSkippedInputGlyphCount = 1 + inputMatch.matchOrSkipCount;
		const lookaheadMatch = kbMatchCoverageSequence(
			s,
			query.lookup,
			query.skipFlags,
			base,
			unpacked.lookaheadCoverageOffsets,
			unpacked.lookaheadCount,
			inputMatch.onePastMatchGlyph,
			false,
		);

		if (
			backtrackMatch.matchCount == unpacked.backtrackCount &&
			matchingInputGlyphCount == unpacked.inputCount &&
			lookaheadMatch.matchCount == unpacked.lookaheadCount
		) {
			result.records = unpacked.records;
			result.recordCount = unpacked.recordCount;
			result.inputSequenceCountIncludingSkippedGlyphs =
				matchedOrSkippedInputGlyphCount & 0xFFFF;
			result.onePastLastGlyphMatched = inputMatch.onePastMatchGlyph;
			result.matched = true;
		}
	}
	return result;
}
