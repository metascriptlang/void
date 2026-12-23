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

function readCount(
	m: Readonly<Span<uint8>>,
	at: int64,
	byteSwap: boolean,
): int32 {
	const value = m.kbU16(at);
	return byteSwap ? kbSwap16(value) : value;
}

export function kbUnpackReverseChainSubstitution(
	m: Readonly<Span<uint8>>,
	subst: int64,
	byteSwap: boolean,
): KbUnpackedReverseChainSubstitution {
	const backtrackCoverageOffsets = subst + 6;
	const backtrackCount = readCount(m, subst + 4, byteSwap);
	const lookaheadCoverageOffsets =
		backtrackCoverageOffsets + (backtrackCount as int64) * 2 + 2;
	const lookaheadCount = readCount(
		m,
		backtrackCoverageOffsets + (backtrackCount as int64) * 2,
		byteSwap,
	);
	const substituteGlyphIds =
		lookaheadCoverageOffsets + (lookaheadCount as int64) * 2 + 2;
	const glyphCount = readCount(
		m,
		lookaheadCoverageOffsets + (lookaheadCount as int64) * 2,
		byteSwap,
	);
	return {
		backtrackCoverageOffsets,
		lookaheadCoverageOffsets,
		substituteGlyphIds,
		backtrackCount,
		lookaheadCount,
		glyphCount,
	};
}

export function kbUnpackChainedSequenceRule(
	m: Readonly<Span<uint8>>,
	rule: int64,
	byteSwap: boolean,
): KbUnpackedChainedSequenceRule {
	const backtrack = rule + 2;
	const backtrackCount = readCount(m, rule, byteSwap);
	const input = backtrack + (backtrackCount as int64) * 2 + 2;
	const inputCount = readCount(
		m,
		backtrack + (backtrackCount as int64) * 2,
		byteSwap,
	);
	const lookahead = input + (inputCount as int64) * 2;
	const lookaheadCount = readCount(
		m,
		input + ((inputCount as int64) - 1) * 2,
		byteSwap,
	);
	const records = lookahead + (lookaheadCount as int64) * 2 + 2;
	const recordCount = readCount(
		m,
		lookahead + (lookaheadCount as int64) * 2,
		byteSwap,
	);
	return {
		input,
		backtrack,
		lookahead,
		records,
		backtrackCount,
		inputCount,
		lookaheadCount,
		recordCount,
	};
}

export function kbUnpackChainedSequenceContext3(
	m: Readonly<Span<uint8>>,
	subst: int64,
	byteSwap: boolean,
): KbUnpackedChainedSequenceContext3 {
	const backtrackCoverageOffsets = subst + 4;
	const backtrackCount = readCount(m, subst + 2, byteSwap);
	const inputCoverageOffsets =
		backtrackCoverageOffsets + (backtrackCount as int64) * 2 + 2;
	const inputCount = readCount(
		m,
		backtrackCoverageOffsets + (backtrackCount as int64) * 2,
		byteSwap,
	);
	const lookaheadCoverageOffsets =
		inputCoverageOffsets + (inputCount as int64) * 2 + 2;
	const lookaheadCount = readCount(
		m,
		inputCoverageOffsets + (inputCount as int64) * 2,
		byteSwap,
	);
	const records = lookaheadCoverageOffsets + (lookaheadCount as int64) * 2 + 2;
	const recordCount = readCount(
		m,
		lookaheadCoverageOffsets + (lookaheadCount as int64) * 2,
		byteSwap,
	);
	return {
		backtrackCoverageOffsets,
		inputCoverageOffsets,
		lookaheadCoverageOffsets,
		records,
		backtrackCount,
		inputCount,
		lookaheadCount,
		recordCount,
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
