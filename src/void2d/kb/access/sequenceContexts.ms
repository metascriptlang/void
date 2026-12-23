import { kbSwap16, kbU16 } from "../blob";
import { offsetAt, optionalOffsetAt } from "./offsets";

export struct KbUnpackedChainedSequenceRule {
	input: int64;
	backtrack: int64;
	lookahead: int64;
	records: int64;
	backtrackCount: int32;
	inputCount: int32;
	lookaheadCount: int32;
	recordCount: int32;
}

export struct KbUnpackedChainedSequenceContext3 {
	backtrackCoverageOffsets: int64;
	inputCoverageOffsets: int64;
	lookaheadCoverageOffsets: int64;
	records: int64;
	backtrackCount: int32;
	inputCount: int32;
	lookaheadCount: int32;
	recordCount: int32;
}

export struct KbUnpackedReverseChainSubstitution {
	backtrackCoverageOffsets: int64;
	lookaheadCoverageOffsets: int64;
	substituteGlyphIds: int64;
	backtrackCount: int32;
	lookaheadCount: int32;
	glyphCount: int32;
}

struct KbCountedArray {
	at: int64;
	count: int32;
	after: int64;
}

function countedArray(
	m: Readonly<Span<uint8>>,
	countAt: int64,
	byteSwap: boolean,
	countedButNotStored: int64,
): KbCountedArray {
	const stored = m.kbU16(countAt);
	const count = byteSwap ? kbSwap16(stored) : stored;
	const at = countAt + 2;
	return { at, count, after: at + ((count as int64) - countedButNotStored) * 2 };
}

export function kbUnpackReverseChainSubstitution(
	m: Readonly<Span<uint8>>,
	subst: int64,
	byteSwap: boolean,
): KbUnpackedReverseChainSubstitution {
	const backtrack = countedArray(m, subst + 4, byteSwap, 0);
	const lookahead = countedArray(m, backtrack.after, byteSwap, 0);
	const glyphs = countedArray(m, lookahead.after, byteSwap, 0);
	return {
		backtrackCoverageOffsets: backtrack.at,
		lookaheadCoverageOffsets: lookahead.at,
		substituteGlyphIds: glyphs.at,
		backtrackCount: backtrack.count,
		lookaheadCount: lookahead.count,
		glyphCount: glyphs.count,
	};
}

export function kbUnpackChainedSequenceRule(
	m: Readonly<Span<uint8>>,
	rule: int64,
	byteSwap: boolean,
): KbUnpackedChainedSequenceRule {
	const backtrack = countedArray(m, rule, byteSwap, 0);
	const input = countedArray(m, backtrack.after, byteSwap, 1);
	const lookahead = countedArray(m, input.after, byteSwap, 0);
	const records = countedArray(m, lookahead.after, byteSwap, 0);
	return {
		input: input.at,
		backtrack: backtrack.at,
		lookahead: lookahead.at,
		records: records.at,
		backtrackCount: backtrack.count,
		inputCount: input.count,
		lookaheadCount: lookahead.count,
		recordCount: records.count,
	};
}

export function kbUnpackChainedSequenceContext3(
	m: Readonly<Span<uint8>>,
	subst: int64,
	byteSwap: boolean,
): KbUnpackedChainedSequenceContext3 {
	const backtrack = countedArray(m, subst + 2, byteSwap, 0);
	const input = countedArray(m, backtrack.after, byteSwap, 0);
	const lookahead = countedArray(m, input.after, byteSwap, 0);
	const records = countedArray(m, lookahead.after, byteSwap, 0);
	return {
		backtrackCoverageOffsets: backtrack.at,
		inputCoverageOffsets: input.at,
		lookaheadCoverageOffsets: lookahead.at,
		records: records.at,
		backtrackCount: backtrack.count,
		inputCount: input.count,
		lookaheadCount: lookahead.count,
		recordCount: records.count,
	};
}

export function kbGetSequenceRuleSet(
	m: Readonly<Span<uint8>>,
	context: int64,
	index: int64,
): int64 {
	return optionalOffsetAt(m, context, context + 6, index);
}

export function kbGetSequenceRule(
	m: Readonly<Span<uint8>>,
	set: int64,
	index: int64,
): int64 {
	return offsetAt(m, set, set + 2, index);
}

export function kbGetClassSequenceRuleSet(
	m: Readonly<Span<uint8>>,
	context: int64,
	index: int64,
): int64 {
	if (index >= m.kbU16(context + 6)) {
		return 0;
	}
	return optionalOffsetAt(m, context, context + 8, index);
}

export function kbGetClassSequenceRule(
	m: Readonly<Span<uint8>>,
	set: int64,
	index: int64,
): int64 {
	return offsetAt(m, set, set + 2, index);
}

export function kbGetChainedSequenceRuleSet(
	m: Readonly<Span<uint8>>,
	context: int64,
	index: int64,
): int64 {
	return optionalOffsetAt(m, context, context + 6, index);
}

export function kbGetChainedSequenceRule(
	m: Readonly<Span<uint8>>,
	set: int64,
	index: int64,
): int64 {
	return offsetAt(m, set, set + 2, index);
}

export function kbGetChainedClassSequenceRuleSet(
	m: Readonly<Span<uint8>>,
	context: int64,
	index: int64,
): int64 {
	return optionalOffsetAt(m, context, context + 12, index);
}

export function kbGetChainedClassSequenceRule(
	m: Readonly<Span<uint8>>,
	set: int64,
	index: int64,
): int64 {
	return offsetAt(m, set, set + 2, index);
}
