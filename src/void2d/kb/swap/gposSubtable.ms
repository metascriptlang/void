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
import {
	KbSwapContext,
	kbAlreadyVisited,
	kbSwapArray16Context,
	kbSwapCountedArray16,
} from "./context";
import { kbSwapCoverage, swapDevice, kbSwapClassDefinition } from "./commonTables";
import {
	swapSequenceContextSubtable,
	swapChainedSequenceContextSubtable,
} from "./sequenceContexts";

function swapAnchor(m: Span<uint8>, c: KbSwapContext, anchor: int64): void {
	if (kbAlreadyVisited(c, anchor)) {
		return;
	}
	m.kbSwapU16At(anchor);
	const u16Count: int64 = match (m.kbU16(anchor)) {
		2 => 3,
		3 => 4,
		_ => 2,
	};
	kbSwapArray16Context(m, c, anchor + 2, u16Count);
}

function swapMarkArray(m: Span<uint8>, c: KbSwapContext, markArray: int64): void {
	if (kbAlreadyVisited(c, markArray)) {
		return;
	}
	m.kbSwapU16At(markArray);
	kbSwapArray16Context(m, c, markArray + 2, m.kbUn16(markArray) * 2);
	for (let index: int64 = 0; index < m.kbUn16(markArray); index++) {
		const markRecord = markArray + 2 + index * 4;
		swapAnchor(m, c, markArray + m.kbUn16(markRecord + 2));
	}
}

function swapBaseArray(
	m: Span<uint8>,
	c: KbSwapContext,
	markClassCount: int64,
	array: int64,
): void {
	if (kbAlreadyVisited(c, array)) {
		return;
	}
	m.kbSwapU16At(array);
	const anchorOffsets = array + 2;
	const anchorCount = kbUn(kbWrap32(m.kbUn16(array) * markClassCount));
	kbSwapArray16Context(m, c, anchorOffsets, anchorCount);
	for (let index: int64 = 0; index < m.kbUn16(array) * markClassCount; index++) {
		const offset = m.kbUn16(anchorOffsets + index * 2);
		if (offset != 0) {
			swapAnchor(m, c, array + offset);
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

function swapSingleAdjustment(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	m.kbSwapU16At(base + 4);
	match (m.kbU16(base)) {
		1 => {
			swapValueRecord(m, c, base, m.kbU16(base + 4), base + 6);
		},
		2 => {
			m.kbSwapU16At(base + 6);
			let at = base + 8;
			for (let index: int64 = 0; index < m.kbUn16(base + 6); index++) {
				at += swapValueRecord(m, c, base, m.kbU16(base + 4), at) * 2;
			}
		},
		_ => {
		},
	};
}

function swapPairSet(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
	set: int64,
	pairRecordSize: int64,
): void {
	m.kbSwapU16At(set);
	for (let index: int64 = 0; index < m.kbUn16(set); index++) {
		const pairRecord = set + 2 + index * pairRecordSize * 2;
		m.kbSwapU16At(pairRecord);

		const first = pairRecord + KB_SIZE_PAIR_VALUE_RECORD;
		const second = first + swapValueRecord(m, c, set, m.kbU16(base + 4), first) * 2;
		swapValueRecord(m, c, set, m.kbU16(base + 6), second);
	}
}

function swapPairsByGlyph(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	kbSwapArray16Context(m, c, base + 4, 3);
	const setOffsets = base + KB_SIZE_PAIR_ADJUSTMENT_1;
	kbSwapArray16Context(m, c, setOffsets, m.kbUn16(base + 8));

	const size1 = kbPopCount32(m.kbU16(base + 4));
	const size2 = kbPopCount32(m.kbU16(base + 6));
	const pairRecordSize = size1 + size2 + 1;
	for (let index: int64 = 0; index < m.kbUn16(base + 8); index++) {
		const set = base + m.kbUn16(setOffsets + index * 2);
		if (!kbAlreadyVisited(c, set)) {
			swapPairSet(m, c, base, set, pairRecordSize);
		}
	}
}

function swapPairsByClass(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	kbSwapArray16Context(m, c, base + 4, 6);
	kbSwapClassDefinition(m, c, base + m.kbUn16(base + 8));
	kbSwapClassDefinition(m, c, base + m.kbUn16(base + 10));

	const size1 = kbPopCount32(m.kbU16(base + 4));
	const size2 = kbPopCount32(m.kbU16(base + 6));
	let recordPair = base + KB_SIZE_PAIR_ADJUSTMENT_2;
	for (let index: int64 = 0; index < m.kbUn16(base + 12) * m.kbUn16(base + 14); index++) {
		swapValueRecord(m, c, base, m.kbU16(base + 4), recordPair);
		recordPair += size1 * 2;
		swapValueRecord(m, c, base, m.kbU16(base + 6), recordPair);
		recordPair += size2 * 2;
	}
}

function swapPairAdjustment(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	match (m.kbU16(base)) {
		1 => {
			swapPairsByGlyph(m, c, base);
		},
		2 => {
			swapPairsByClass(m, c, base);
		},
		_ => {
		},
	};
}

function swapCursive(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	m.kbSwapU16At(base + 4);
	kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4) * 2);
	for (let index: int64 = 0; index < m.kbUn16(base + 4); index++) {
		const entryExit = base + 6 + index * 4;
		if (m.kbU16(entryExit) != 0) {
			swapAnchor(m, c, base + m.kbUn16(entryExit));
		}
		if (m.kbU16(entryExit + 2) != 0) {
			swapAnchor(m, c, base + m.kbUn16(entryExit + 2));
		}
	}
}

function swapMarkHeader(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	kbSwapArray16Context(m, c, base + 4, 4);
	kbSwapCoverage(m, c, base + m.kbUn16(base + 4));
	swapMarkArray(m, c, base + m.kbUn16(base + 8));
}

function swapLigatureAttach(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
	attach: int64,
): void {
	m.kbSwapU16At(attach);
	const anchorCount = kbUn(kbWrap32(m.kbUn16(attach) * m.kbUn16(base + 6)));
	kbSwapArray16Context(m, c, attach + 2, anchorCount);
	for (let component: int64 = 0; component < m.kbUn16(attach); component++) {
		for (let markClass: int32 = 0; markClass < m.kbUn16(base + 6); markClass++) {
			swapAnchor(m, c, kbGetLigatureAttachAnchor(m, base, attach, markClass, component));
		}
	}
}

function swapLigatureArray(m: Span<uint8>, c: KbSwapContext, base: int64): void {
	const ligatureArray = base + m.kbUn16(base + 10);
	if (kbAlreadyVisited(c, ligatureArray)) {
		return;
	}
	kbSwapCountedArray16(m, c, ligatureArray);
	for (let index: int64 = 0; index < m.kbUn16(ligatureArray); index++) {
		const attach = kbGetLigatureAttach(m, ligatureArray, index);
		if (!kbAlreadyVisited(c, attach)) {
			swapLigatureAttach(m, c, base, attach);
		}
	}
}

export function kbSwapGposLookupSubtable(
	m: Span<uint8>,
	c: KbSwapContext,
	lookupType: int32,
	base: int64,
): void {
	if (kbAlreadyVisited(c, base)) {
		return;
	}
	m.kbSwapU16At(base);
	if (kbLookupBeginsWithCoverage(true, lookupType, m.kbU16(base))) {
		m.kbSwapU16At(base + 2);
		kbSwapCoverage(m, c, base + m.kbUn16(base + 2));
	}

	match (lookupType) {
		1 => {
			swapSingleAdjustment(m, c, base);
		},
		2 => {
			swapPairAdjustment(m, c, base);
		},
		3 => {
			swapCursive(m, c, base);
		},
		4 | 6 => {
			swapMarkHeader(m, c, base);
			swapBaseArray(m, c, m.kbUn16(base + 6), base + m.kbUn16(base + 10));
		},
		5 => {
			swapMarkHeader(m, c, base);
			swapLigatureArray(m, c, base);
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
			kbSwapGposLookupSubtable(m, c, m.kbU16(base + 2), base + m.kbU32(base + 4));
		},
		_ => {
		},
	};
}
