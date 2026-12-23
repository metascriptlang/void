import { KbUnpackedLookup, kbCoverGlyph } from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import { KB_GLYPH_CLASS_MARK, KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_GENERATED_BY_GSUB,
	KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB,
	KB_SKIP_FLAG_ZWJ,
	KB_SKIP_FLAG_ZWNJ,
	KB_UNICODE_FLAG_DEFAULT_IGNORABLE,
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
	let result = true;
	const classValue = s.storage.glyphs[glyph].classValue as int32;

	if (classValue != 0) {
		if (classValue > 31) {
			throw kbBoundsFail(
				"glyph class too large for the lookup flag shift",
				classValue as int64,
			);
		}
		if ((lookup.flags & (1 << classValue)) != 0) {
			result = false;
		}
	}

	if (result && classValue == KB_GLYPH_CLASS_MARK) {
		if ((lookup.flags & KB_LOOKUP_FLAG_MARK_ATTACHMENT_CLASS_FILTER) != 0) {
			const desiredMarkAttachmentClass = lookup.flags >> 8;
			if (
				(s.storage.glyphs[glyph].markAttachmentClass as int32) !=
				desiredMarkAttachmentClass
			) {
				result = false;
			}
		}

		if (result && lookup.markFilteringSet != 0) {
			const cover = kbCoverGlyph(
				s.font.blob[0 .. s.font.blob.length],
				lookup.markFilteringSet,
				s.storage.glyphs[glyph].id as int32,
			);
			if (!cover.valid) {
				result = false;
			}
		}
	}
	return result;
}

export function kbSkipGlyph(
	s: KbScratch,
	glyph: int32,
	lookup: KbUnpackedLookup,
	skipFlags: uint32,
): boolean {
	let result = false;
	if (!kbGlyphPassesLookupFilter(s, glyph, lookup)) {
		result = true;
	} else {
		const skipDefaultIgnorable =
			(s.storage.glyphs[glyph].flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) == 0 &&
			(s.storage.glyphs[glyph].unicodeFlags & KB_UNICODE_FLAG_DEFAULT_IGNORABLE) != 0;
		if (skipDefaultIgnorable) {
			const codepoint = s.storage.glyphs[glyph].codepoint;
			if (codepoint >= 0xE0020 && codepoint <= 0xE007F) {
				result =
					(skipFlags & KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB) !=
					0;
			} else {
				result = match (codepoint) {
					0x34F | 0x180B | 0x180C | 0x180D | 0x180F => (skipFlags &
						KB_SKIP_FLAG_DEFAULT_IGNORABLES_NOT_SKIPPED_BY_GSUB) !=
						0,
					0x200C => (skipFlags & KB_SKIP_FLAG_ZWNJ) != 0,
					0x200D => (skipFlags & KB_SKIP_FLAG_ZWJ) != 0,
					_ => true,
				};
			}
		}
	}
	return result;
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

		if (!kbSkipGlyph(s, atGlyph, lookup, skipFlags)) {
			const cover = kbCoverGlyph(
				m,
				coverage,
				s.storage.glyphs[atGlyph].id as int32,
			);
			if (cover.valid) {
				coverageIndex += 1;
			} else {
				break;
			}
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
