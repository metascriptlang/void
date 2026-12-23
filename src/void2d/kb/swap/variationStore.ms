import {
	KB_SIZE_DELTA_SET_INDEX_MAP,
	KB_SIZE_ITEM_VARIATION_DATA,
	KB_SIZE_VARIATION_REGION_LIST,
	kbSwap16,
	kbSwap32,
	kbUn,
	kbWrap32,
	kbU8,
	kbU16,
	kbUn16,
	kbU32,
	kbSetU16,
	kbSetU32,
	kbSwapU16At,
	kbSwapU32At,
} from "../blob";
import {
	KbSwapContext,
	kbSwapArray16Context,
	kbSwapArray32Context,
	kbAlreadyVisited,
} from "./context";

export function kbSwapDeltaSetIndexMap(m: Span<uint8>, c: KbSwapContext, map: int64): void {
	if (kbAlreadyVisited(c, map)) {
		return;
	}
	const format = m.kbU8(map);
	const minimumSize = KB_SIZE_DELTA_SET_INDEX_MAP + (format == 0 ? 2 : 4);
	const bytesPerEntry = ((m.kbU8(map + 1) >> 4) & 0x3) + 1;
	if (map + minimumSize > c.fileEnd) {
		c.error = true;
		return;
	}

	let entries: int64 = 0;
	let entryCount: int64 = 0;
	match (format) {
		0 => {
			m.kbSwapU16At(map + 2);
			entries = map + 4;
			entryCount = m.kbUn16(map + 2);
		},
		1 => {
			m.kbSwapU32At(map + 2);
			entries = map + 6;
			entryCount = m.kbU32(map + 2);
		},
		_ => {
		},
	};
	if (entries + entryCount * (bytesPerEntry as int64) > c.fileEnd) {
		c.error = true;
	}

	match (bytesPerEntry) {
		1 => {
		},
		2 => {
			kbSwapArray16Context(m, c, entries, entryCount);
		},
		4 => {
			kbSwapArray32Context(m, c, entries, entryCount);
		},
		_ => {
			c.error = true;
		},
	};
}

function swapVariationRegionList(m: Span<uint8>, c: KbSwapContext, list: int64): void {
	if (kbAlreadyVisited(c, list)) {
		return;
	}
	kbSwapArray16Context(m, c, list, 2);
	const axisCount = kbWrap32(m.kbUn16(list + 2) * m.kbUn16(list));
	const regionAxes = list + KB_SIZE_VARIATION_REGION_LIST;
	kbSwapArray16Context(m, c, regionAxes, kbUn(kbWrap32(axisCount * 3)));
}

function swapItemVariationData(m: Span<uint8>, c: KbSwapContext, data: int64): void {
	if (kbAlreadyVisited(c, data)) {
		return;
	}
	kbSwapArray16Context(m, c, data, 3);
	const regionIndices = data + KB_SIZE_ITEM_VARIATION_DATA;
	if (!kbSwapArray16Context(m, c, regionIndices, m.kbUn16(data + 4))) {
		return;
	}

	const wordDeltaCount = m.kbUn16(data + 2) & 0x7FFF;
	const deltaRowSize = m.kbUn16(data + 4) + wordDeltaCount;
	let deltaRow = regionIndices + m.kbUn16(data + 4) * 2;
	for (let item: int64 = 0; item < m.kbUn16(data); item++) {
		if (!kbSwapArray16Context(m, c, deltaRow, wordDeltaCount)) {
			break;
		}
		deltaRow += deltaRowSize;
	}
}

export function kbSwapItemVariationStore(m: Span<uint8>, c: KbSwapContext, store: int64): void {
	if (kbAlreadyVisited(c, store)) {
		return;
	}
	const regionListOffsetAt = store + 2;
	const dataCountAt = store + 6;
	const dataOffsets = store + 8;
	const variationRegionListOffset = kbSwap32(m.kbU32(regionListOffsetAt));
	const itemVariationDataCount = kbSwap16(m.kbU16(dataCountAt)) as int64;

	swapVariationRegionList(m, c, store + variationRegionListOffset);
	if (kbSwapArray32Context(m, c, dataOffsets, itemVariationDataCount)) {
		for (let index: int64 = 0; index < itemVariationDataCount; index++) {
			const offset = m.kbU32(dataOffsets + index * 4);
			if (offset != 0) {
				swapItemVariationData(m, c, store + offset);
			}
		}
	}

	m.kbSwapU16At(store);
	m.kbSetU32(regionListOffsetAt, variationRegionListOffset);
	m.kbSetU16(dataCountAt, itemVariationDataCount as int32);
}
