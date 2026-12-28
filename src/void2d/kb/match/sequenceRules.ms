import { KbUnpackedLookup, kbGlyphClassFromTable } from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import { KbSequenceMatch, kbGlyphPassesLookupFilter, kbSkipGlyph } from "./skip";

export struct KbSequenceQuery {
	lookup: KbUnpackedLookup;
	base: int64;
	coverIndex: int64;
	atGlyph: int32;
	skipFlags: uint32;
}

export struct KbSequenceLookupResult {
	records: int64;
	onePastLastGlyphMatched: int32;
	matched: boolean;
	recordCount: int32;
	inputSequenceCountIncludingSkippedGlyphs: int32;
}

export struct KbGlyphScan {
	cursor: int32;
	backward: boolean;
	traversed: int32;
	skippedMatchable: boolean;
	glyphs: int32[];
	offsets: int32[];
}

export const MAX_SEQUENCE_ARRAY: int32 = 64;

export function pushChecked(array: int32[], value: int32): void {
	if (array.length >= MAX_SEQUENCE_ARRAY) {
		throw kbBoundsFail("sequence match needs more than 64 entries", array.length as int64);
	}
	array.push(value);
}

function neighbour(s: KbScratch, glyph: int32, backward: boolean): int32 {
	return backward ? s.storage.glyphs[glyph].prev : s.storage.glyphs[glyph].next;
}

export function scanFrom(s: KbScratch, atGlyph: int32, backward: boolean): KbGlyphScan {
	return {
		cursor: neighbour(s, atGlyph, backward),
		backward,
		traversed: 1,
		skippedMatchable: false,
		glyphs: [],
		offsets: [],
	};
}

export function nextScanned(
	this ref scan: KbGlyphScan,
	s: KbScratch,
	query: Readonly<KbSequenceQuery>,
): int32 {
	while (scan.cursor != KB_GLYPH_SENTINEL) {
		const glyph = scan.cursor;
		const offset = scan.traversed & 0xFFFF;
		scan.cursor = neighbour(s, glyph, scan.backward);
		scan.traversed += 1;
		if (!kbSkipGlyph(s, glyph, query.lookup, query.skipFlags)) {
			pushChecked(scan.glyphs, glyph);
			pushChecked(scan.offsets, offset);
			return glyph;
		}
		scan.skippedMatchable ||= kbGlyphPassesLookupFilter(s, glyph, query.lookup);
	}
	return KB_GLYPH_SENTINEL;
}

export function comparedValue(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	glyph: int32,
	classDefinition: int64 | null,
): int32 {
	const id = s.storage.glyphs[glyph].id as int32;
	if (classDefinition == null) {
		return id;
	}
	if (classDefinition == 0) {
		throw kbBoundsFail("class definition offset is null", 0);
	}
	return kbGlyphClassFromTable(m, classDefinition, id).classValue;
}

export function arrayMatches(
	m: Readonly<Span<uint8>>,
	values: int32[],
	valuesFrom: int32,
	at: int64,
	count: int64,
): boolean {
	let difference = 0;
	for (let i: int64 = 0; i < count; i++) {
		difference |= (values[valuesFrom + i] & 0xFFFF) ^ m.kbU16(at + i * 2);
	}
	return difference == 0;
}

export function matchNamedSequence(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: Readonly<KbSequenceQuery>,
	at: int64,
	count: int64,
	classDefinition: int64 | null,
	from: int32,
	backward: boolean,
): KbSequenceMatch {
	let glyph = from;
	let matched: int64 = 0;
	let traversed: int32 = 0;
	while (glyph != KB_GLYPH_SENTINEL && matched < count) {
		if (
			comparedValue(s, m, glyph, classDefinition) == m.kbU16(at + matched * 2) &&
			kbGlyphPassesLookupFilter(s, glyph, query.lookup)
		) {
			matched += 1;
		} else if (!kbSkipGlyph(s, glyph, query.lookup, query.skipFlags)) {
			break;
		}
		glyph = neighbour(s, glyph, backward);
		traversed += 1;
	}
	return {
		onePastMatchGlyph: glyph,
		matchCount: matched as int32,
		matchOrSkipCount: traversed,
	};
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

export function acceptRule(
	this ref result: KbSequenceLookupResult,
	s: KbScratch,
	scan: Readonly<KbGlyphScan>,
	inputCount: int32,
	records: int64,
	recordCount: int32,
): void {
	result.records = records;
	result.recordCount = recordCount;
	result.inputSequenceCountIncludingSkippedGlyphs = 1;
	if (inputCount > 1) {
		const last = inputCount - 2;
		result.inputSequenceCountIncludingSkippedGlyphs = scan.offsets[last] + 1;
		result.onePastLastGlyphMatched = s.storage.glyphs[scan.glyphs[last]].next;
	}
	result.matched = true;
}

export function acceptNamedRule(
	this ref result: KbSequenceLookupResult,
	input: KbSequenceMatch,
	records: int64,
	recordCount: int32,
): void {
	result.records = records;
	result.recordCount = recordCount;
	result.inputSequenceCountIncludingSkippedGlyphs = 1 + input.matchOrSkipCount;
	result.onePastLastGlyphMatched = input.onePastMatchGlyph;
	result.matched = true;
}
