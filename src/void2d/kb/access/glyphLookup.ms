import { kbU16, kbUn16 } from "../blob";

export struct KbCoverGlyphResult {
	valid: boolean;
	index: int64;
}

export struct KbGlyphClassResult {
	found: boolean;
	classValue: int32;
}

@inline function firstRecordReaching(
	m: Readonly<Span<uint8>>,
	records: int64,
	count: int64,
	stride: int64,
	keyAt: int64,
	key: int64,
): int64 {
	let record = records;
	let left = count;
	while (left > 1) {
		const half = left / 2;
		record =
			m.kbU16(record + (half - 1) * stride + keyAt) < key ? record + half * stride : record;
		left -= half;
	}
	return record;
}

export function kbGlyphClassFromTable(
	m: Readonly<Span<uint8>>,
	classDefinitionBase: int64,
	id: int64,
): KbGlyphClassResult {
	match (m.kbU16(classDefinitionBase)) {
		1 => {
			const offset = id - m.kbU16(classDefinitionBase + 2);
			if (offset >= 0 && offset < m.kbU16(classDefinitionBase + 4)) {
				const classValue = m.kbU16(classDefinitionBase + 6 + offset * 2);
				return { found: true, classValue };
			}
		},
		2 => {
			const rangeCount = m.kbUn16(classDefinitionBase + 2);
			if (rangeCount != 0) {
				const ranges = classDefinitionBase + 4;
				const range = firstRecordReaching(m, ranges, rangeCount, 6, 2, id);
				if (id >= m.kbU16(range) && id <= m.kbU16(range + 2)) {
					return { found: true, classValue: m.kbU16(range + 4) };
				}
			}
		},
		_ => {
		},
	};
	return { found: false, classValue: 0 };
}

export function kbCoverGlyph(
	m: Readonly<Span<uint8>>,
	coverage: int64,
	glyphId: int32,
): KbCoverGlyphResult {
	const count = m.kbUn16(coverage + 2);
	if (count != 0) {
		match (m.kbU16(coverage)) {
			1 => {
				const first = coverage + 4;
				const found = firstRecordReaching(m, first, count, 2, 0, glyphId);
				if (glyphId == m.kbU16(found)) {
					return { valid: true, index: (found - first) / 2 };
				}
			},
			2 => {
				const range = firstRecordReaching(m, coverage + 4, count, 6, 2, glyphId);
				const start = m.kbU16(range);
				if (glyphId >= start && glyphId <= m.kbU16(range + 2)) {
					return { valid: true, index: m.kbU16(range + 4) + glyphId - start };
				}
			},
			_ => {
			},
		};
	}
	return { valid: false, index: 0 };
}
