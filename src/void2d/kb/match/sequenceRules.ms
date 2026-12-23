import { kbGlyphClassFromTable } from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KbScratch } from "../scratch";

export struct KbSequenceLookupResult {
	records: int64;
	onePastLastGlyphMatched: int32;
	matched: boolean;
	recordCount: int32;
	inputSequenceCountIncludingSkippedGlyphs: int32;
}

export const MAX_SEQUENCE_ARRAY: int32 = 64;

export function arrayMatches(
	m: Readonly<Span<uint8>>,
	ids: int32[],
	idsFrom: int32,
	at: int64,
	count: int64,
): boolean {
	let difference = 0;
	for (let i: int64 = 0; i < count; i++) {
		difference |= (ids[idsFrom + i] & 0xFFFF) ^ m.kbU16(at + i * 2);
	}
	return difference == 0;
}

export function classDefinitionClass(
	m: Readonly<Span<uint8>>,
	classDefinition: int64,
	id: int32,
): int32 {
	if (classDefinition == 0) {
		throw kbBoundsFail("class definition offset is null", 0);
	}
	return kbGlyphClassFromTable(m, classDefinition, id).classValue;
}

export function pushChecked(array: int32[], value: int32): void {
	if (array.length >= MAX_SEQUENCE_ARRAY) {
		throw kbBoundsFail(
			"sequence match needs more than 64 entries",
			array.length as int64,
		);
	}
	array.push(value);
}

export function emptyResult(s: KbScratch, atGlyph: int32): KbSequenceLookupResult {
	return {
		records: 0,
		onePastLastGlyphMatched: s.storage.glyphs[atGlyph].next,
		matched: false,
		recordCount: 0,
		inputSequenceCountIncludingSkippedGlyphs: 0,
	};
}
