import {
	KB_BLOB_TABLE_ID_HEAD,
	KB_BLOB_TABLE_ID_HHEA,
	KB_BLOB_TABLE_ID_HMTX,
	KB_BLOB_TABLE_ID_HVAR,
	kbBlobTableData,
	kbU16,
	kbU32,
	kbU8,
} from "../blob";
import { KbShapeConfig } from "../config";
import {
	KB_GLYPH_CLASS_MARK,
	KB_GLYPH_SENTINEL,
	KbGlyph,
	kbIsDefaultIgnorable,
} from "../glyph";
import { kbItemVariationStoreDelta, kbRound32 } from "../resolve";
import { KbScratch } from "../scratch";
import { KB_SHAPER_MYANMAR, KB_SHAPER_USE } from "../shapeTables";

struct KbVariationIndex {
	outer: int64;
	inner: int64;
}

struct KbLongMetrics {
	hmtx: int64;
	count: int64;
	defaultAdvance: int32;
}

function readLongMetrics(m: Readonly<Span<uint8>>): KbLongMetrics {
	const head = m.kbBlobTableData(KB_BLOB_TABLE_ID_HEAD);
	const hhea = m.kbBlobTableData(KB_BLOB_TABLE_ID_HHEA);
	const hmtx = m.kbBlobTableData(KB_BLOB_TABLE_ID_HMTX);
	const hasLongMetrics = hhea != 0 && hmtx != 0;
	return {
		hmtx: hasLongMetrics ? hmtx : 0,
		count: hasLongMetrics ? (m.kbU16(hhea + 34) as int64) : 0,
		defaultAdvance: head != 0 ? m.kbU16(head + 18) / 2 : 1024,
	};
}

function longAdvance(
	metrics: Readonly<KbLongMetrics>,
	m: Readonly<Span<uint8>>,
	id: int64,
): int32 {
	return m.kbU16(metrics.hmtx + (id < metrics.count ? id : metrics.count - 1) * 4);
}

function advanceOf(
	metrics: Readonly<KbLongMetrics>,
	m: Readonly<Span<uint8>>,
	glyphs: KbGlyph[],
	glyph: int32,
): int32 {
	if (metrics.hmtx == 0) {
		return metrics.defaultAdvance;
	}
	if (kbIsDefaultIgnorable(glyphs, glyph)) {
		return 0;
	}
	return longAdvance(metrics, m, glyphs[glyph].id as int64);
}

export function kbHasNoWidth(m: Readonly<Span<uint8>>, id: int64): boolean {
	const metrics = readLongMetrics(m);
	return id != 0 && metrics.hmtx != 0 && longAdvance(metrics, m, id) == 0;
}

function advanceVariationIndex(
	m: Readonly<Span<uint8>>,
	hvar: int64,
	id: int64,
): KbVariationIndex {
	const advanceMapOffset = m.kbU32(hvar + 8);
	if (advanceMapOffset == 0) {
		return { outer: 0, inner: id };
	}

	const map = hvar + advanceMapOffset;
	let mapCount: int64 = 0;
	let entries: int64 = 0;
	match (m.kbU8(map)) {
		0 => {
			mapCount = m.kbU16(map + 2);
			entries = map + 4;
		},
		1 => {
			mapCount = m.kbU32(map + 2);
			entries = map + 6;
		},
		_ => {
		},
	};
	if (mapCount == 0) {
		return { outer: 0, inner: id };
	}

	const entryFormat = m.kbU8(map + 1);
	const bytesPerEntry = ((entryFormat >> 4) & 3) + 1;
	const innerBits = ((entryFormat & 0xF) + 1) as int64;
	const at = entries + (id < mapCount ? id : mapCount - 1) * bytesPerEntry;
	const entry: int64 = match (bytesPerEntry) {
		1 => m.kbU8(at) as int64,
		2 => m.kbU16(at) as int64,
		4 => m.kbU32(at),
		_ => 0,
	};
	return { outer: entry >> innerBits, inner: entry & (((1 as int64) << innerBits) - 1) };
}

export function kbGposMetrics(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	config: KbShapeConfig,
): void {
	const glyphs = s.storage.glyphs;
	const clearMarkAdvances =
		config.shaper == KB_SHAPER_MYANMAR || config.shaper == KB_SHAPER_USE;
	const metrics = readLongMetrics(m);
	const hvar = m.kbBlobTableData(KB_BLOB_TABLE_ID_HVAR);
	const hvarStore = hvar != 0 ? hvar + m.kbU32(hvar + 4) : 0;

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		glyphs[glyph].markOrdering = 0;

		let advance = advanceOf(metrics, m, glyphs, glyph);
		if (hvar != 0) {
			const variation = advanceVariationIndex(m, hvar, glyphs[glyph].id as int64);
			const delta: float32 = s.hasVariationVector
				? kbItemVariationStoreDelta(
						m,
						hvarStore,
						variation.outer,
						variation.inner,
						s.variationVectorNormalized,
					)
				: 0;
			advance = (advance + kbRound32(delta)) & 0xFFFF;
		}

		if (!clearMarkAdvances || (glyphs[glyph].classValue as int32) != KB_GLYPH_CLASS_MARK) {
			glyphs[glyph].advanceX = advance;
		}
		glyph = glyphs[glyph].next;
	}
}
