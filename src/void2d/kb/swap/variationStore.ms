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

export function kbSwapDeltaSetIndexMap(
	m: Span<uint8>,
	c: KbSwapContext,
	map: int64,
): void {
	if (!kbAlreadyVisited(c, map)) {
		const format = m.kbU8(map);
		const minimumSize = KB_SIZE_DELTA_SET_INDEX_MAP + (format == 0 ? 2 : 4);
		const bytesPerEntry = ((m.kbU8(map + 1) >> 4) & 0x3) + 1;

		if (map + minimumSize <= c.fileEnd) {
			let entries: int64 = 0;
			let entryCount: int64 = 0;

			if (format == 0) {
				m.kbSwapU16At(map + 2);
				entries = map + 4;
				entryCount = m.kbUn16(map + 2);
			} else if (format == 1) {
				m.kbSwapU32At(map + 2);
				entries = map + 6;
				entryCount = m.kbU32(map + 2);
			}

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
		} else {
			c.error = true;
		}
	}
}

export function kbSwapItemVariationStore(
	m: Span<uint8>,
	c: KbSwapContext,
	store: int64,
): void {
	if (!kbAlreadyVisited(c, store)) {
		const regionListOffsetAt = store + 2;
		const dataCountAt = store + 6;
		const dataOffsets = store + 8;

		const variationRegionListOffset = kbSwap32(m.kbU32(regionListOffsetAt));
		const itemVariationDataCount = kbSwap16(m.kbU16(dataCountAt)) as int64;

		const variationRegionList = store + variationRegionListOffset;
		if (!kbAlreadyVisited(c, variationRegionList)) {
			const regionAxes = variationRegionList + KB_SIZE_VARIATION_REGION_LIST;

			kbSwapArray16Context(m, c, variationRegionList, 2);
			kbSwapArray16Context(
				m,
				c,
				regionAxes,
				kbUn(
					kbWrap32(
						kbWrap32(
							m.kbUn16(variationRegionList + 2) * m.kbUn16(variationRegionList),
						) * 3,
					),
				),
			);
		}

		if (kbSwapArray32Context(m, c, dataOffsets, itemVariationDataCount)) {
			for (let dataIndex: int64 = 0; dataIndex <
			itemVariationDataCount; dataIndex++) {
				const offset = m.kbU32(dataOffsets + dataIndex * 4);

				if (offset != 0) {
					const data = store + offset;

					if (!kbAlreadyVisited(c, data)) {
						kbSwapArray16Context(m, c, data, 3);

						const regionIndices = data + KB_SIZE_ITEM_VARIATION_DATA;
						if (kbSwapArray16Context(m, c, regionIndices, m.kbUn16(data + 4))) {
							const wordDeltaCount = m.kbUn16(data + 2) & 0x7FFF;

							let deltaRow = regionIndices + m.kbUn16(data + 4) * 2;
							const deltaRowSize = m.kbUn16(data + 4) + wordDeltaCount;
							for (let dataItemIndex: int64 = 0; dataItemIndex <
							m.kbUn16(data); dataItemIndex++) {
								if (!kbSwapArray16Context(m, c, deltaRow, wordDeltaCount)) {
									break;
								}
								deltaRow += deltaRowSize;
							}
						}
					}
				}
			}
		}

		m.kbSwapU16At(store);
		m.kbSetU32(regionListOffsetAt, variationRegionListOffset);
		m.kbSetU16(dataCountAt, itemVariationDataCount as int32);
	}
}
