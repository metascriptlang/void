import { kbGlyphClassFromTable } from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { kbNextGlyph } from "../match";
import { KbResolvedValueRecord, kbResolveValueRecord } from "../resolve";
import { KbScratch } from "../scratch";
import { KB_GLYPH_FLAG_USED_IN_GPOS } from "../shapeTables";
import { KbGposStep } from "./step";

function popCount16(value: int32): int32 {
	let count: int32 = 0;
	let rest = value;
	while (rest != 0) {
		count += rest & 1;
		rest = rest >> 1;
	}
	return count;
}

function applyValueRecord(s: KbScratch, glyph: int32, record: KbResolvedValueRecord): void {
	s.storage.glyphs[glyph].offsetX += record.placementX;
	s.storage.glyphs[glyph].offsetY += record.placementY;
	s.storage.glyphs[glyph].advanceX += record.advanceX;
	s.storage.glyphs[glyph].advanceY += record.advanceY;
	s.storage.glyphs[glyph].flags |= KB_GLYPH_FLAG_USED_IN_GPOS;
}

function unhandledFormat(kind: string, format: int32, base: int64): int64 {
	throw kbBoundsFail(`unhandled ${kind} adjustment format ${format}`, base);
}

export function singleAdjustment(
	this ref step: KbGposStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const base = step.base;
	const format = m.kbU16(base);
	const valueFormat = m.kbU16(base + 4);
	const recordSize = popCount16(valueFormat) as int64;
	const record: int64 = match (format) {
		1 => base + 6,
		2 => base + 8 + recordSize * 2 * step.coverIndex,
		_ => unhandledFormat("single", format, base),
	};
	applyValueRecord(s, step.glyph, kbResolveValueRecord(s, base, valueFormat, record));
	return true;
}

function pairRecordByGlyph(
	m: Readonly<Span<uint8>>,
	set: int64,
	valueSize: int64,
	nextGlyphId: int32,
): int64 {
	const pairRecordSize = valueSize + 1;
	let pairCount = m.kbU16(set) as int64;
	let record = set + 2;

	while (pairCount > 1) {
		const halfCount = pairCount / 2;
		const onePastProbe = record + halfCount * pairRecordSize * 2;
		const probe = onePastProbe - pairRecordSize * 2;
		if (m.kbU16(probe) < nextGlyphId) {
			record = onePastProbe;
		}
		pairCount -= halfCount;
	}
	return m.kbU16(record) == nextGlyphId ? record + 2 : 0;
}

function pairRecordByClass(
	m: Readonly<Span<uint8>>,
	base: int64,
	valueSize: int64,
	glyphId: int32,
	nextGlyphId: int32,
): int64 {
	const class1 = kbGlyphClassFromTable(m, base + m.kbU16(base + 8), glyphId).classValue;
	const class2 = kbGlyphClassFromTable(m, base + m.kbU16(base + 10), nextGlyphId).classValue;
	const class1Count = m.kbU16(base + 12);
	const class2Count = m.kbU16(base + 14);
	if (class1 >= class1Count || class2 >= class2Count) {
		return 0;
	}
	const recordIndex = (class1 as int64) * (class2Count as int64) + (class2 as int64);
	return base + 16 + recordIndex * valueSize * 2;
}

export function pairAdjustment(
	this ref step: KbGposStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const glyphs = s.storage.glyphs;
	const base = step.base;
	const nextGlyph = kbNextGlyph(
		s,
		step.lookup,
		glyphs[step.glyph].next,
		step.regularSkipFlags,
		false,
	);
	if (nextGlyph == KB_GLYPH_SENTINEL) {
		return false;
	}

	const glyphId = glyphs[step.glyph].id as int32;
	const nextGlyphId = glyphs[nextGlyph].id as int32;
	const valueFormat1 = m.kbU16(base + 4);
	const valueFormat2 = m.kbU16(base + 6);
	const size1 = popCount16(valueFormat1) as int64;
	const valueSize = size1 + (popCount16(valueFormat2) as int64);
	const format = m.kbU16(base);
	const record: int64 = match (format) {
		1 => pairRecordByGlyph(
			m,
			base + m.kbU16(base + 10 + step.coverIndex * 2),
			valueSize,
			nextGlyphId,
		),
		2 => pairRecordByClass(m, base, valueSize, glyphId, nextGlyphId),
		_ => unhandledFormat("pair", format, base),
	};
	if (record == 0) {
		return false;
	}

	applyValueRecord(s, step.glyph, kbResolveValueRecord(s, base, valueFormat1, record));
	glyphs[nextGlyph].flags |= KB_GLYPH_FLAG_USED_IN_GPOS;
	step.onePastLastGlyph = glyphs[step.glyph].next;

	if (valueFormat2 != 0) {
		const second = kbResolveValueRecord(s, base, valueFormat2, record + size1 * 2);
		applyValueRecord(s, nextGlyph, second);
		step.onePastLastGlyph = glyphs[nextGlyph].next;
	}
	return true;
}
