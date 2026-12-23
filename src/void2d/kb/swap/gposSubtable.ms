import {
	KB_SIZE_PAIR_ADJUSTMENT_1,
	KB_SIZE_PAIR_ADJUSTMENT_2,
	KB_SIZE_PAIR_VALUE_RECORD,
	kbPopCount32,
	kbUn,
	kbWrap32,
	kbU16,
	kbUn16,
	kbU32,
	kbSwapU16At,
	kbSwapU32At,
} from "../blob";
import {
	kbGetLigatureAttach,
	kbGetLigatureAttachAnchor,
	kbLookupBeginsWithCoverage,
	kbUnpackValueRecord,
} from "../access";
import { KbSwapContext, kbSwapArray16Context, kbAlreadyVisited } from "./context";
import { kbSwapCoverage, swapDevice, kbSwapClassDefinition } from "./commonTables";
import {
	swapSequenceContextSubtable,
	swapChainedSequenceContextSubtable,
} from "./sequenceContexts";

function swapAnchor(m: Span<uint8>, c: KbSwapContext, anchor: int64): void {
	if (!kbAlreadyVisited(c, anchor)) {
		m.kbSwapU16At(anchor);

		const u16Count: int64 = match (m.kbU16(anchor)) {2 => 3,3 => 4,_ => 2,};
		kbSwapArray16Context(m, c, anchor + 2, u16Count);
	}
}

function swapBaseArray(
	m: Span<uint8>,
	c: KbSwapContext,
	markClassCount: int64,
	array: int64,
): void {
	if (!kbAlreadyVisited(c, array)) {
		m.kbSwapU16At(array);

		const baseAnchorOffsets = array + 2;
		kbSwapArray16Context(
			m,
			c,
			baseAnchorOffsets,
			kbUn(kbWrap32(m.kbUn16(array) * markClassCount)),
		);

		for (let offsetIndex: int64 = 0; offsetIndex <
		m.kbUn16(array) * markClassCount; offsetIndex++) {
			const offset = m.kbUn16(baseAnchorOffsets + offsetIndex * 2);
			if (offset != 0) {
				swapAnchor(m, c, array + offset);
			}
		}
	}
}

function swapValueRecord(
	m: Span<uint8>,
	c: KbSwapContext,
	parent: int64,
	valueFormat: int32,
	record: int64,
): int64 {
	if (valueFormat == 0) {
		return 0;
	}
	kbSwapArray16Context(m, c, record, kbPopCount32(valueFormat));

	const unpacked = kbUnpackValueRecord(m, parent, valueFormat, record);
	swapDevice(m, c, unpacked.placementXDevice);
	swapDevice(m, c, unpacked.placementYDevice);
	swapDevice(m, c, unpacked.advanceXDevice);
	swapDevice(m, c, unpacked.advanceYDevice);
	return unpacked.size as int64;
}

function swapMarkArray(
	m: Span<uint8>,
	c: KbSwapContext,
	markArray: int64,
): void {
	if (!kbAlreadyVisited(c, markArray)) {
		m.kbSwapU16At(markArray);
		kbSwapArray16Context(m, c, markArray + 2, m.kbUn16(markArray) * 2);

		const markRecords = markArray + 2;
		for (let markRecordIndex: int64 = 0; markRecordIndex <
		m.kbUn16(markArray); markRecordIndex++) {
			const markRecord = markRecords + markRecordIndex * 4;
			swapAnchor(m, c, markArray + m.kbUn16(markRecord + 2));
		}
	}
}

export function kbSwapGposLookupSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	lookupType: int32,
	base: int64,
): void {
	if (!kbAlreadyVisited(c, base)) {
		m.kbSwapU16At(base);

		if (kbLookupBeginsWithCoverage(true, lookupType, m.kbU16(base))) {
			m.kbSwapU16At(base + 2);
			kbSwapCoverage(m, c, base + m.kbUn16(base + 2));
		}

		match (lookupType) {
			1 => {
				m.kbSwapU16At(base + 4);

				match (m.kbU16(base)) {
					1 => {
						swapValueRecord(m, c, base, m.kbU16(base + 4), base + 6);
					},
					2 => {
						m.kbSwapU16At(base + 6);

						let at = base + 8;
						for (let recordIndex: int64 = 0; recordIndex <
						m.kbUn16(base + 6); recordIndex++) {
							const size = swapValueRecord(m, c, base, m.kbU16(base + 4), at);
							at += size * 2;
						}
					},
					_ => {
					},
				};
			},
			2 => {
				match (m.kbU16(base)) {
					1 => {
						kbSwapArray16Context(m, c, base + 4, 3);

						const setOffsets = base + KB_SIZE_PAIR_ADJUSTMENT_1;
						kbSwapArray16Context(m, c, setOffsets, m.kbUn16(base + 8));

						const size1 = kbPopCount32(m.kbU16(base + 4));
						const size2 = kbPopCount32(m.kbU16(base + 6));
						const pairRecordSize = size1 + size2 + 1;

						for (let setIndex: int64 = 0; setIndex <
						m.kbUn16(base + 8); setIndex++) {
							const set = base + m.kbUn16(setOffsets + setIndex * 2);

							if (!kbAlreadyVisited(c, set)) {
								m.kbSwapU16At(set);

								const at = set + 2;

								for (let recordIndex: int64 = 0; recordIndex <
								m.kbUn16(set); recordIndex++) {
									const pairRecord = at + recordIndex * pairRecordSize * 2;

									m.kbSwapU16At(pairRecord);
									let record = pairRecord + KB_SIZE_PAIR_VALUE_RECORD;

									const size = swapValueRecord(
										m,
										c,
										set,
										m.kbU16(base + 4),
										record,
									);
									record += size * 2;
									swapValueRecord(m, c, set, m.kbU16(base + 6), record);
								}
							}
						}
					},
					2 => {
						kbSwapArray16Context(m, c, base + 4, 6);

						kbSwapClassDefinition(m, c, base + m.kbUn16(base + 8));
						kbSwapClassDefinition(m, c, base + m.kbUn16(base + 10));

						const size1 = kbPopCount32(m.kbU16(base + 4));
						const size2 = kbPopCount32(m.kbU16(base + 6));

						let recordPair = base + KB_SIZE_PAIR_ADJUSTMENT_2;
						for (let recordIndex: int64 = 0; recordIndex <
						m.kbUn16(base + 12) * m.kbUn16(base + 14); recordIndex++) {
							swapValueRecord(m, c, base, m.kbU16(base + 4), recordPair);
							recordPair += size1 * 2;

							swapValueRecord(m, c, base, m.kbU16(base + 6), recordPair);
							recordPair += size2 * 2;
						}
					},
					_ => {
					},
				};
			},
			3 => {
				m.kbSwapU16At(base + 4);
				kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4) * 2);

				const entryExits = base + 6;
				for (let entryExitIndex: int64 = 0; entryExitIndex <
				m.kbUn16(base + 4); entryExitIndex++) {
					const entryExit = entryExits + entryExitIndex * 4;

					if (m.kbU16(entryExit) != 0) {
						swapAnchor(m, c, base + m.kbUn16(entryExit));
					}

					if (m.kbU16(entryExit + 2) != 0) {
						swapAnchor(m, c, base + m.kbUn16(entryExit + 2));
					}
				}
			},
			4 | 6 => {
				kbSwapArray16Context(m, c, base + 4, 4);

				kbSwapCoverage(m, c, base + m.kbUn16(base + 4));
				swapMarkArray(m, c, base + m.kbUn16(base + 8));
				swapBaseArray(m, c, m.kbUn16(base + 6), base + m.kbUn16(base + 10));
			},
			5 => {
				kbSwapArray16Context(m, c, base + 4, 4);

				kbSwapCoverage(m, c, base + m.kbUn16(base + 4));
				swapMarkArray(m, c, base + m.kbUn16(base + 8));

				const ligatureArray = base + m.kbUn16(base + 10);
				if (!kbAlreadyVisited(c, ligatureArray)) {
					m.kbSwapU16At(ligatureArray);
					kbSwapArray16Context(
						m,
						c,
						ligatureArray + 2,
						m.kbUn16(ligatureArray),
					);

					for (let attachIndex: int64 = 0; attachIndex <
					m.kbUn16(ligatureArray); attachIndex++) {
						const attach = kbGetLigatureAttach(m, ligatureArray, attachIndex);

						if (!kbAlreadyVisited(c, attach)) {
							m.kbSwapU16At(attach);

							const attachAnchorOffsets = attach + 2;
							kbSwapArray16Context(
								m,
								c,
								attachAnchorOffsets,
								kbUn(kbWrap32(m.kbUn16(attach) * m.kbUn16(base + 6))),
							);

							for (let componentIndex: int64 = 0; componentIndex <
							m.kbUn16(attach); componentIndex++) {
								for (let markClass: int64 = 0; markClass <
								m.kbUn16(base + 6); markClass++) {
									const anchor = kbGetLigatureAttachAnchor(
										m,
										base,
										attach,
										markClass as int32,
										componentIndex,
									);
									swapAnchor(m, c, anchor);
								}
							}
						}
					}
				}
			},
			7 => {
				swapSequenceContextSubtable(m, c, base);
			},
			8 => {
				swapChainedSequenceContextSubtable(m, c, base);
			},
			9 => {
				m.kbSwapU16At(base + 2);
				m.kbSwapU32At(base + 4);

				kbSwapGposLookupSubtable(
					m,
					c,
					m.kbU16(base + 2),
					base + m.kbU32(base + 4),
				);
			},
			_ => {
			},
		};
	}
}
