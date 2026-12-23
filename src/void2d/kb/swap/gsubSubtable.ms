import { KB_SIZE_LIGATURE, kbUn, kbU16, kbUn16, kbU32, kbSwapU16At, kbSwapU32At } from "../blob";
import {
	kbGetLigature,
	kbGetLigatureSet,
	kbGetSequence,
	kbLookupBeginsWithCoverage,
	kbUnpackReverseChainSubstitution,
} from "../access";
import {
	KbSwapContext,
	kbAlreadyVisited,
	kbSwapArray16Context,
	kbSwapCountedArray16,
} from "./context";
import { kbSwapCoverage, swapCoverages } from "./commonTables";
import {
	swapSequenceContextSubtable,
	swapChainedSequenceContextSubtable,
} from "./sequenceContexts";

function swapSingle(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	m.kbSwapU16At(base + 4);
	if (m.kbU16(base) == 2) {
		kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4));
	}
}

function swapSequences(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	kbSwapCountedArray16(m, c, base + 4);
	for (let index: int64 = 0; index < m.kbUn16(base + 4); index++) {
		const sequence = kbGetSequence(m, base, index);
		if (!kbAlreadyVisited(c, sequence)) {
			kbSwapCountedArray16(m, c, sequence);
		}
	}
}

function swapLigatureSet(m: Span<uint8>, c: KbSwapContext, set: int64): void {
	kbSwapCountedArray16(m, c, set);
	for (let index: int64 = 0; index < m.kbUn16(set); index++) {
		const ligature = kbGetLigature(m, set, index);
		if (!kbAlreadyVisited(c, ligature)) {
			kbSwapArray16Context(m, c, ligature, 2);
			kbSwapArray16Context(
				m,
				c,
				ligature + KB_SIZE_LIGATURE,
				kbUn(m.kbUn16(ligature + 2) - 1),
			);
		}
	}
}

function swapLigatures(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	kbSwapCountedArray16(m, c, base + 4);
	for (let index: int64 = 0; index < m.kbUn16(base + 4); index++) {
		const set = kbGetLigatureSet(m, base, index);
		if (!kbAlreadyVisited(c, set)) {
			swapLigatureSet(m, c, set);
		}
	}
}

function swapReverseChain(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	const chain = kbUnpackReverseChainSubstitution(m, base, true);
	const u16Count =
		(chain.backtrackCount as int64) +
		(chain.glyphCount as int64) +
		(chain.lookaheadCount as int64) +
		3;
	kbSwapArray16Context(m, c, base + 4, u16Count);

	swapCoverages(m, c, base, chain.backtrackCoverageOffsets, chain.backtrackCount);
	swapCoverages(m, c, base, chain.lookaheadCoverageOffsets, chain.lookaheadCount);
}

function swapSubstitution(
	m: Span<uint8>,
	c: KbSwapContext,
	lookupType: int32,
	base: int64,
): void {
	m.kbSwapU16At(base);
	if (kbLookupBeginsWithCoverage(false, lookupType, m.kbU16(base))) {
		m.kbSwapU16At(base + 2);
		kbSwapCoverage(m, c, base + m.kbUn16(base + 2));
	}

	match (lookupType) {
		1 => {
			swapSingle(m, c, base);
		},
		2 | 3 => {
			swapSequences(m, c, base);
		},
		4 => {
			swapLigatures(m, c, base);
		},
		5 => {
			swapSequenceContextSubtable(m, c, base);
		},
		6 => {
			swapChainedSequenceContextSubtable(m, c, base);
		},
		8 => {
			swapReverseChain(m, c, base);
		},
		_ => {
		},
	};
}

export function kbSwapGsubLookupSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	firstLookupType: int32,
	subtable: int64,
): void {
	let lookupType = firstLookupType;
	let base = subtable;
	while (!kbAlreadyVisited(c, base)) {
		if (lookupType != 7) {
			swapSubstitution(m, c, lookupType, base);
			return;
		}
		m.kbSwapU16At(base);
		m.kbSwapU16At(base + 2);
		m.kbSwapU32At(base + 4);
		lookupType = m.kbU16(base + 2);
		base += m.kbU32(base + 4);
	}
}
