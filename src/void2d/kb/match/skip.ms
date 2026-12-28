import { KbUnpackedLookup, kbCoverGlyph } from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_CLASS_MARK, KB_GLYPH_SENTINEL, kbIsDefaultIgnorable } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB,
	KB_SKIP_FLAG_ZWJ,
	KB_SKIP_FLAG_ZWNJ,
} from "../shapeTables";

export const KB_LOOKUP_FLAG_RIGHT_TO_LEFT: int32 = 1 << 0;
const KB_LOOKUP_FLAG_MARK_ATTACHMENT_CLASS_FILTER: int32 = 0xFF00;

export function kbSkipFlagsGsubRegular(requestedFlags: uint32): uint32 {
	return requestedFlags & KB_SKIP_FLAG_ZWJ;
}

export function kbSkipFlagsGsubSequence(requestedFlags: uint32): uint32 {
	return KB_SKIP_FLAG_ZWJ | (requestedFlags & KB_SKIP_FLAG_ZWNJ);
}

export function kbSkipFlagsGposRegular(requestedFlags: uint32): uint32 {
	return (
		(requestedFlags & KB_SKIP_FLAG_ZWJ) |
		KB_SKIP_FLAG_ZWNJ |
		KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB
	);
}

export function kbSkipFlagsGposSequence(requestedFlags: uint32): uint32 {
	return (
		KB_SKIP_FLAG_ZWJ |
		KB_SKIP_FLAG_ZWNJ |
		KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB
	);
}

export struct KbSequenceMatch {
	onePastMatchGlyph: int32;
	matchCount: int32;
	matchOrSkipCount: int32;
}

export function kbGlyphPassesLookupFilter(
	s: KbScratch,
	glyph: int32,
	lookup: KbUnpackedLookup,
): boolean {
	const glyphs = s.storage.glyphs;
	const classValue = glyphs[glyph].classValue as int32;
	if (classValue > 31) {
		throw kbBoundsFail(
			"glyph class too large for the lookup flag shift",
			classValue as int64,
		);
	}
	if (classValue != 0 && (lookup.flags & (1 << classValue)) != 0) {
		return false;
	}
	if (classValue != KB_GLYPH_CLASS_MARK) {
		return true;
	}

	if (
		(lookup.flags & KB_LOOKUP_FLAG_MARK_ATTACHMENT_CLASS_FILTER) != 0 &&
		(glyphs[glyph].markAttachmentClass as int32) != lookup.flags >> 8
	) {
		return false;
	}
	return (
		lookup.markFilteringSet == 0 ||
		kbCoverGlyph(
			s.font.blob[0 .. s.font.blob.length],
			lookup.markFilteringSet,
			glyphs[glyph].id as int32,
		).valid
	);
}

export function kbSkipGlyph(
	s: KbScratch,
	glyph: int32,
	lookup: KbUnpackedLookup,
	skipFlags: uint32,
): boolean {
	if (!kbGlyphPassesLookupFilter(s, glyph, lookup)) {
		return true;
	}
	if (!kbIsDefaultIgnorable(s.storage.glyphs, glyph)) {
		return false;
	}
	const codepoint = s.storage.glyphs[glyph].codepoint;
	const skippedOnlyWith: uint32 = match (codepoint) {
		0x34F | 0x180B | 0x180C | 0x180D | 0x180F =>
			KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB,
		0x200C => KB_SKIP_FLAG_ZWNJ,
		0x200D => KB_SKIP_FLAG_ZWJ,
		_ => codepoint >= 0xE0020 && codepoint <= 0xE007F
			? KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB
			: 0,
	};
	return skippedOnlyWith == 0 || (skipFlags & skippedOnlyWith) != 0;
}

export function kbNextGlyph(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	atGlyph: int32,
	skipFlags: uint32,
	backward: boolean,
): int32 {
	let current = atGlyph;
	while (current != KB_GLYPH_SENTINEL) {
		if (!kbSkipGlyph(s, current, lookup, skipFlags)) {
			return current;
		}
		current = backward
			? s.storage.glyphs[current].prev
			: s.storage.glyphs[current].next;
	}
	return KB_GLYPH_SENTINEL;
}

export function kbMatchCoverageSequence(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	skipFlags: uint32,
	base: int64,
	coverageOffsets: int64,
	coverageCount: int64,
	startGlyph: int32,
	backward: boolean,
): KbSequenceMatch {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	let atGlyph = startGlyph;
	let coverageIndex: int64 = 0;
	let glyphCounter: int64 = 0;
	while (atGlyph != KB_GLYPH_SENTINEL && coverageIndex < coverageCount) {
		const coverage = base + m.kbU16(coverageOffsets + coverageIndex * 2);

		const covered = kbCoverGlyph(m, coverage, s.storage.glyphs[atGlyph].id as int32).valid;
		if (covered && kbGlyphPassesLookupFilter(s, atGlyph, lookup)) {
			coverageIndex += 1;
		} else if (!kbSkipGlyph(s, atGlyph, lookup, skipFlags)) {
			break;
		}

		atGlyph = backward
			? s.storage.glyphs[atGlyph].prev
			: s.storage.glyphs[atGlyph].next;
		glyphCounter += 1;
	}

	return {
		onePastMatchGlyph: atGlyph,
		matchCount: (coverageIndex & 0xFFFF) as int32,
		matchOrSkipCount: (glyphCounter & 0xFFFF) as int32,
	};
}
