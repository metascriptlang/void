import { KB_SIZE_LIGATURE, kbUn, kbU16, kbUn16, kbU32, kbSwapU16At, kbSwapU32At } from "../blob";
import {
	kbGetAlternateSet,
	kbGetLigature,
	kbGetLigatureSet,
	kbGetSequence,
	kbLookupBeginsWithCoverage,
	kbUnpackReverseChainSubstitution,
} from "../access";
import { KbSwapContext, kbSwapArray16Context, kbAlreadyVisited } from "./context";
import { kbSwapCoverage, swapCoverages } from "./commonTables";
import {
	swapSequenceContextSubtable,
	swapChainedSequenceContextSubtable,
} from "./sequenceContexts";

export function kbSwapGsubLookupSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	lookupTypeIn: int32,
	baseIn: int64,
): void {
	let lookupType = lookupTypeIn;
	let base = baseIn;
	let swap = !kbAlreadyVisited(c, base);
	while (swap && lookupType == 7) {
		m.kbSwapU16At(base);
		m.kbSwapU16At(base + 2);
		m.kbSwapU32At(base + 4);

		const next = base + m.kbU32(base + 4);
		lookupType = m.kbU16(base + 2);
		base = next;

		swap = !kbAlreadyVisited(c, base);
	}

	if (swap) {
		m.kbSwapU16At(base);

		if (kbLookupBeginsWithCoverage(false, lookupType, m.kbU16(base))) {
			m.kbSwapU16At(base + 2);
			kbSwapCoverage(m, c, base + m.kbUn16(base + 2));
		}

		match (lookupType) {
			1 => {
				m.kbSwapU16At(base + 4);

				if (m.kbU16(base) == 2) {
					kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4));
				}
			},
			2 => {
				m.kbSwapU16At(base + 4);
				kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4));

				for (let sequenceIndex: int64 = 0; sequenceIndex <
				m.kbUn16(base + 4); sequenceIndex++) {
					const sequence = kbGetSequence(m, base, sequenceIndex);

					if (!kbAlreadyVisited(c, sequence)) {
						m.kbSwapU16At(sequence);
						kbSwapArray16Context(m, c, sequence + 2, m.kbUn16(sequence));
					}
				}
			},
			3 => {
				m.kbSwapU16At(base + 4);
				kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4));

				for (let setIndex: int64 = 0; setIndex <
				m.kbUn16(base + 4); setIndex++) {
					const set = kbGetAlternateSet(m, base, setIndex);

					if (!kbAlreadyVisited(c, set)) {
						m.kbSwapU16At(set);
						kbSwapArray16Context(m, c, set + 2, m.kbUn16(set));
					}
				}
			},
			4 => {
				m.kbSwapU16At(base + 4);
				kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4));

				for (let setIndex: int64 = 0; setIndex <
				m.kbUn16(base + 4); setIndex++) {
					const set = kbGetLigatureSet(m, base, setIndex);

					if (!kbAlreadyVisited(c, set)) {
						m.kbSwapU16At(set);
						kbSwapArray16Context(m, c, set + 2, m.kbUn16(set));

						for (let ligatureIndex: int64 = 0; ligatureIndex <
						m.kbUn16(set); ligatureIndex++) {
							const ligature = kbGetLigature(m, set, ligatureIndex);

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
				}
			},
			5 => {
				swapSequenceContextSubtable(m, c, base);
			},
			6 => {
				swapChainedSequenceContextSubtable(m, c, base);
			},
			8 => {
				const unpacked = kbUnpackReverseChainSubstitution(m, base, true);

				const u16Count =
					(unpacked.backtrackCount as int64) +
					(unpacked.glyphCount as int64) +
					(unpacked.lookaheadCount as int64) +
					3;
				kbSwapArray16Context(m, c, base + 4, u16Count);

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
					unpacked.lookaheadCoverageOffsets,
					unpacked.lookaheadCount,
				);
			},
			_ => {
			},
		};
	}
}
