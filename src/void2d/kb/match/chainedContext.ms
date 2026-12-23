import {
	KbUnpackedLookup,
	kbCoverGlyph,
	kbGetChainedClassSequenceRule,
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
	arrayMatches,
	classDefinitionClass,
	pushChecked,
	emptyResult,
} from "./sequenceRules";
import { kbSkipGlyph, kbMatchCoverageSequence } from "./skip";

export function chainedSequenceContext1(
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
	let backtrackGlyph = s.storage.glyphs[atGlyph].prev;

	const set = kbGetChainedSequenceRuleSet(m, base, coverIndex);
	if (set != 0) {
		const backtrackIds: int32[] = [];
		const inputIds: int32[] = [];
		const inputOffsets: int32[] = [];
		const inputGlyphs: int32[] = [];

		const ruleCount = m.kbU16(set);
		for (let ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
			const rule = kbGetChainedSequenceRule(m, set, ruleIndex);
			const unpacked = kbUnpackChainedSequenceRule(m, rule, false);
			if (unpacked.inputCount == 0) {
				throw kbBoundsFail("chained rule with no input glyph", rule);
			}

			while (
				backtrackGlyph != KB_GLYPH_SENTINEL &&
				backtrackIds.length < unpacked.backtrackCount
			) {
				if (
					!kbSkipGlyph(s, backtrackGlyph, lookup, skipFlags)
				) {
					pushChecked(
						backtrackIds,
						s.storage.glyphs[backtrackGlyph].id as int32,
					);
				}
				backtrackGlyph = s.storage.glyphs[backtrackGlyph].prev;
			}

			const totalInputGlyphsRequired =
				unpacked.inputCount - 1 + unpacked.lookaheadCount;
			while (
				inputGlyph != KB_GLYPH_SENTINEL &&
				inputIds.length < totalInputGlyphsRequired
			) {
				if (!kbSkipGlyph(s, inputGlyph, lookup, skipFlags)) {
					pushChecked(inputGlyphs, inputGlyph);
					pushChecked(inputOffsets, inputGlyphsTraversed & 0xFFFF);
					pushChecked(inputIds, s.storage.glyphs[inputGlyph].id as int32);
				}

				inputGlyph = s.storage.glyphs[inputGlyph].next;
				inputGlyphsTraversed += 1;
			}

			if (
				backtrackIds.length >= unpacked.backtrackCount &&
				inputIds.length >= totalInputGlyphsRequired &&
				arrayMatches(
					m,
					backtrackIds,
					0,
					unpacked.backtrack,
					unpacked.backtrackCount,
				) &&
				arrayMatches(m, inputIds, 0, unpacked.input, unpacked.inputCount - 1) &&
				arrayMatches(
					m,
					inputIds,
					unpacked.inputCount - 1,
					unpacked.lookahead,
					unpacked.lookaheadCount,
				)
			) {
				result.records = unpacked.records;
				result.recordCount = unpacked.recordCount;
				result.inputSequenceCountIncludingSkippedGlyphs = 1;
				if (unpacked.inputCount > 1) {
					result.inputSequenceCountIncludingSkippedGlyphs =
						inputOffsets[unpacked.inputCount - 2] + 1;
					result.onePastLastGlyphMatched =
						s.storage.glyphs[inputGlyphs[unpacked.inputCount - 2]].next;
				}
				result.matched = true;
				break;
			}
		}
	}
	return result;
}

export function chainedSequenceContext2(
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
	let backtrackGlyph = s.storage.glyphs[atGlyph].prev;

	const backtrackClassDefinition: int64 =
		m.kbU16(base + 4) != 0 ? base + m.kbU16(base + 4) : 0;
	const inputClassDefinition: int64 =
		m.kbU16(base + 6) != 0 ? base + m.kbU16(base + 6) : 0;
	const lookaheadClassDefinition: int64 =
		m.kbU16(base + 8) != 0 ? base + m.kbU16(base + 8) : 0;
	const ruleSetCount = m.kbU16(base + 10);

	const backtrackClasses: int32[] = [];
	const inputClasses: int32[] = [];
	const inputClassOffsets: int32[] = [];
	const inputGlyphs: int32[] = [];
	const lookaheadClasses: int32[] = [];

	const currentGlyphClass = classDefinitionClass(
		m,
		inputClassDefinition,
		s.storage.glyphs[atGlyph].id as int32,
	);
	const set =
		currentGlyphClass < ruleSetCount
			? kbGetChainedClassSequenceRuleSet(m, base, currentGlyphClass)
			: 0;

	if (set != 0) {
		const ruleCount = m.kbU16(set);
		for (let ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
			const rule = kbGetChainedClassSequenceRule(m, set, ruleIndex);
			const unpacked = kbUnpackChainedSequenceRule(m, rule, false);
			if (unpacked.inputCount == 0) {
				throw kbBoundsFail("chained rule with no input class", rule);
			}

			while (
				backtrackGlyph != KB_GLYPH_SENTINEL &&
				backtrackClasses.length < unpacked.backtrackCount
			) {
				if (
					!kbSkipGlyph(s, backtrackGlyph, lookup, skipFlags)
				) {
					pushChecked(
						backtrackClasses,
						classDefinitionClass(
							m,
							backtrackClassDefinition,
							s.storage.glyphs[backtrackGlyph].id as int32,
						),
					);
				}
				backtrackGlyph = s.storage.glyphs[backtrackGlyph].prev;
			}

			const inputClassCountRequired =
				unpacked.inputCount - 1 + unpacked.lookaheadCount;
			while (
				inputGlyph != KB_GLYPH_SENTINEL &&
				inputClasses.length < inputClassCountRequired
			) {
				if (!kbSkipGlyph(s, inputGlyph, lookup, skipFlags)) {
					const id = s.storage.glyphs[inputGlyph].id as int32;
					const inputClass = classDefinitionClass(m, inputClassDefinition, id);
					let lookaheadClass = inputClass;
					if (
						lookaheadClassDefinition != 0 &&
						lookaheadClassDefinition != inputClassDefinition
					) {
						lookaheadClass = classDefinitionClass(
							m,
							lookaheadClassDefinition,
							id,
						);
					}

					pushChecked(inputGlyphs, inputGlyph);
					pushChecked(inputClassOffsets, inputGlyphsTraversed & 0xFFFF);
					pushChecked(inputClasses, inputClass);
					pushChecked(lookaheadClasses, lookaheadClass);
				}

				inputGlyph = s.storage.glyphs[inputGlyph].next;
				inputGlyphsTraversed += 1;
			}

			if (
				backtrackClasses.length >= unpacked.backtrackCount &&
				inputClasses.length >= inputClassCountRequired &&
				arrayMatches(
					m,
					backtrackClasses,
					0,
					unpacked.backtrack,
					unpacked.backtrackCount,
				) &&
				arrayMatches(
					m,
					inputClasses,
					0,
					unpacked.input,
					unpacked.inputCount - 1,
				) &&
				arrayMatches(
					m,
					lookaheadClasses,
					unpacked.inputCount - 1,
					unpacked.lookahead,
					unpacked.lookaheadCount,
				)
			) {
				result.records = unpacked.records;
				result.recordCount = unpacked.recordCount;
				result.inputSequenceCountIncludingSkippedGlyphs = 1;
				if (unpacked.inputCount > 1) {
					result.inputSequenceCountIncludingSkippedGlyphs =
						inputClassOffsets[unpacked.inputCount - 2] + 1;
					result.onePastLastGlyphMatched =
						s.storage.glyphs[inputGlyphs[unpacked.inputCount - 2]].next;
				}
				result.matched = true;
				break;
			}
		}
	}
	return result;
}

export function chainedSequenceContext3(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	base: int64,
	atGlyph: int32,
	skipFlags: uint32,
): KbSequenceLookupResult {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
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
			lookup,
			skipFlags,
			base,
			unpacked.backtrackCoverageOffsets,
			unpacked.backtrackCount,
			backtrackGlyph,
			true,
		);
		const inputMatch = kbMatchCoverageSequence(
			s,
			lookup,
			skipFlags,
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
			lookup,
			skipFlags,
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
