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
import { KbSwapContext, kbSwapArray16Context, kbAlreadyVisited } from "./context";
import { kbSwapCoverage, kbSwapClassDefinition, swapCoverages } from "./commonTables";

function swapChainedSequenceRuleSet(
	m: Span<uint8>,
	c: KbSwapContext,
	set: int64,
): void {
	if (set != 0 && !kbAlreadyVisited(c, set)) {
		m.kbSwapU16At(set);
		kbSwapArray16Context(m, c, set + 2, m.kbUn16(set));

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
}

function swapSequenceRuleSet(
	m: Span<uint8>,
	c: KbSwapContext,
	set: int64,
): void {
	if (set != 0 && !kbAlreadyVisited(c, set)) {
		m.kbSwapU16At(set);
		kbSwapArray16Context(m, c, set + 2, m.kbUn16(set));

		for (let ruleIndex: int64 = 0; ruleIndex < m.kbUn16(set); ruleIndex++) {
			const rule = kbGetSequenceRule(m, set, ruleIndex);

			if (!kbAlreadyVisited(c, rule)) {
				kbSwapArray16Context(m, c, rule, 2);
				kbSwapArray16Context(
					m,
					c,
					rule + 4,
					kbUn(m.kbUn16(rule) - 1 + m.kbUn16(rule + 2) * 2),
				);
			}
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
			kbSwapArray16Context(
				m,
				c,
				base + KB_SIZE_SEQUENCE_CONTEXT_1,
				m.kbUn16(base + 4),
			);

			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 4); setIndex++) {
				swapSequenceRuleSet(m, c, kbGetSequenceRuleSet(m, base, setIndex));
			}
		},
		2 => {
			kbSwapArray16Context(m, c, base + 4, 2);
			kbSwapArray16Context(
				m,
				c,
				base + KB_SIZE_SEQUENCE_CONTEXT_2,
				m.kbUn16(base + 6),
			);

			const classDefBase = base + m.kbUn16(base + 4);
			kbSwapClassDefinition(m, c, classDefBase);

			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 6); setIndex++) {
				swapSequenceRuleSet(m, c, kbGetClassSequenceRuleSet(m, base, setIndex));
			}
		},
		3 => {
			kbSwapArray16Context(m, c, base + 2, 2);
			kbSwapArray16Context(
				m,
				c,
				base + 6,
				m.kbUn16(base + 2) + 2 * m.kbUn16(base + 4),
			);

			const coverageOffsets = base + 6;
			for (let coverageIndex: int64 = 0; coverageIndex <
			m.kbUn16(base + 2); coverageIndex++) {
				kbSwapCoverage(
					m,
					c,
					base + m.kbUn16(coverageOffsets + coverageIndex * 2),
				);
			}
		},
		_ => {
		},
	};
}

export function swapChainedSequenceContextSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
): void {
	match (m.kbU16(base)) {
		1 => {
			m.kbSwapU16At(base + 4);
			kbSwapArray16Context(
				m,
				c,
				base + KB_SIZE_CHAINED_SEQUENCE_CONTEXT_1,
				m.kbUn16(base + 4),
			);

			for (let setIndex: int64 = 0; setIndex < m.kbUn16(base + 4); setIndex++) {
				swapChainedSequenceRuleSet(
					m,
					c,
					kbGetChainedSequenceRuleSet(m, base, setIndex),
				);
			}
		},
		2 => {
			kbSwapArray16Context(m, c, base + 4, 4);
			kbSwapArray16Context(
				m,
				c,
				base + KB_SIZE_CHAINED_SEQUENCE_CONTEXT_2,
				m.kbUn16(base + 10),
			);

			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 4));
			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 6));
			kbSwapClassDefinition(m, c, base + m.kbUn16(base + 8));

			for (let setIndex: int64 = 0; setIndex <
			m.kbUn16(base + 10); setIndex++) {
				swapChainedSequenceRuleSet(
					m,
					c,
					kbGetChainedClassSequenceRuleSet(m, base, setIndex),
				);
			}
		},
		3 => {
			const unpacked = kbUnpackChainedSequenceContext3(m, base, true);

			const u16Count =
				(unpacked.backtrackCount as int64) +
				(unpacked.inputCount as int64) +
				(unpacked.lookaheadCount as int64) +
				(unpacked.recordCount as int64) * 2 +
				4;
			kbSwapArray16Context(m, c, base + 2, u16Count);

			swapCoverages(
				m,
				c,
				base,
				unpacked.backtrackCoverageOffsets,
				unpacked.backtrackCount,
			);
			swapCoverages(
				m,
				c,
				base,
				unpacked.inputCoverageOffsets,
				unpacked.inputCount,
			);
			swapCoverages(
				m,
				c,
				base,
				unpacked.lookaheadCoverageOffsets,
				unpacked.lookaheadCount,
			);
		},
		_ => {
		},
	};
}
