import {
	KB_SIZE_CHAINED_SEQUENCE_CONTEXT_1,
	KB_SIZE_CHAINED_SEQUENCE_CONTEXT_2,
	KB_SIZE_SEQUENCE_CONTEXT_1,
	KB_SIZE_SEQUENCE_CONTEXT_2,
	kbUn,
	kbU16,
	kbUn16,
	kbSwapU16At,
} from "../blob";
import {
	kbGetChainedClassSequenceRuleSet,
	kbGetChainedSequenceRule,
	kbGetChainedSequenceRuleSet,
	kbGetClassSequenceRuleSet,
	kbGetSequenceRule,
	kbGetSequenceRuleSet,
	kbUnpackChainedSequenceContext3,
	kbUnpackChainedSequenceRule,
} from "../access";
import {
	KbSwapContext,
	kbAlreadyVisited,
	kbSwapArray16Context,
	kbSwapCountedArray16,
} from "./context";
import { kbSwapClassDefinition, kbSwapCoverage, swapCoverages } from "./commonTables";

function swapSequenceRuleSet(m: Span<uint8>, c: KbSwapContext, set: int64): void {
	if (kbAlreadyVisited(c, set)) {
		return;
	}
	kbSwapCountedArray16(m, c, set);
	for (let ruleIndex: int64 = 0; ruleIndex < m.kbUn16(set); ruleIndex++) {
		const rule = kbGetSequenceRule(m, set, ruleIndex);
		if (!kbAlreadyVisited(c, rule)) {
			kbSwapArray16Context(m, c, rule, 2);
			const u16Count = kbUn(m.kbUn16(rule) - 1 + m.kbUn16(rule + 2) * 2);
			kbSwapArray16Context(m, c, rule + 4, u16Count);
		}
	}
}

export function swapSequenceContextSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
): void {
	match (m.kbU16(base)) {
		1 => {
			m.kbSwapU16At(base + 4);
			const setOffsets = base + KB_SIZE_SEQUENCE_CONTEXT_1;
			kbSwapArray16Context(m, c, setOffsets, m.kbUn16(base + 4));
			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 4); setIndex++) {
				swapSequenceRuleSet(m, c, kbGetSequenceRuleSet(m, base, setIndex));
			}
		},
		2 => {
			kbSwapArray16Context(m, c, base + 4, 2);
			const setOffsets = base + KB_SIZE_SEQUENCE_CONTEXT_2;
			kbSwapArray16Context(m, c, setOffsets, m.kbUn16(base + 6));
			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 4));
			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 6); setIndex++) {
				swapSequenceRuleSet(m, c, kbGetClassSequenceRuleSet(m, base, setIndex));
			}
		},
		3 => {
			kbSwapArray16Context(m, c, base + 2, 2);
			const u16Count = m.kbUn16(base + 2) + 2 * m.kbUn16(base + 4);
			kbSwapArray16Context(m, c, base + 6, u16Count);
			for (let index: int64 = 0; index < m.kbUn16(base + 2); index++) {
				kbSwapCoverage(m, c, base + m.kbUn16(base + 6 + index * 2));
			}
		},
		_ => {
		},
	};
}

function swapChainedSequenceRuleSet(m: Span<uint8>, c: KbSwapContext, set: int64): void {
	if (kbAlreadyVisited(c, set)) {
		return;
	}
	kbSwapCountedArray16(m, c, set);
	for (let ruleIndex: int64 = 0; ruleIndex < m.kbUn16(set); ruleIndex++) {
		const rule = kbGetChainedSequenceRule(m, set, ruleIndex);
		if (!kbAlreadyVisited(c, rule)) {
			const unpacked = kbUnpackChainedSequenceRule(m, rule, true);
			const u16Count =
				(unpacked.backtrackCount as int64) +
				(unpacked.inputCount as int64) +
				(unpacked.lookaheadCount as int64) +
				(unpacked.recordCount as int64) * 2 +
				3;
			kbSwapArray16Context(m, c, rule, u16Count);
		}
	}
}

function swapChainedCoverages(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	const chain = kbUnpackChainedSequenceContext3(m, base, true);
	const u16Count =
		(chain.backtrackCount as int64) +
		(chain.inputCount as int64) +
		(chain.lookaheadCount as int64) +
		(chain.recordCount as int64) * 2 +
		4;
	kbSwapArray16Context(m, c, base + 2, u16Count);
	swapCoverages(m, c, base, chain.backtrackCoverageOffsets, chain.backtrackCount);
	swapCoverages(m, c, base, chain.inputCoverageOffsets, chain.inputCount);
	swapCoverages(m, c, base, chain.lookaheadCoverageOffsets, chain.lookaheadCount);
}

export function swapChainedSequenceContextSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
): void {
	match (m.kbU16(base)) {
		1 => {
			m.kbSwapU16At(base + 4);
			const setOffsets = base + KB_SIZE_CHAINED_SEQUENCE_CONTEXT_1;
			kbSwapArray16Context(m, c, setOffsets, m.kbUn16(base + 4));
			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 4); setIndex++) {
				swapChainedSequenceRuleSet(m, c, kbGetChainedSequenceRuleSet(m, base, setIndex));
			}
		},
		2 => {
			kbSwapArray16Context(m, c, base + 4, 4);
			const setOffsets = base + KB_SIZE_CHAINED_SEQUENCE_CONTEXT_2;
			kbSwapArray16Context(m, c, setOffsets, m.kbUn16(base + 10));

			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 4));
			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 6));
			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 8));

			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 10); setIndex++) {
				const set = kbGetChainedClassSequenceRuleSet(m, base, setIndex);
				swapChainedSequenceRuleSet(m, c, set);
			}
		},
		3 => {
			swapChainedCoverages(m, c, base);
		},
		_ => {
		},
	};
}
