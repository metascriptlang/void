import { kbGetSequence } from "../access";
import { kbU16 } from "../blob";
import { kbInsertGlyphAfter } from "../glyph";
import { KbScratch, kbFreeGlyph, kbGsubMutate, kbNextGlyphUid } from "../scratch";
import {
	KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION,
	KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION,
	KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION,
	KB_SUBSTITUTION_RESULT_FLAG_TRIED_TO_INSERT_WHILE_CHECK_ONLY,
} from "../shapeTables";
import { KbGsubStep } from "./step";

function insertSequence(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	sequence: int64,
	glyphCount: int32,
): void {
	const glyphs = s.storage.glyphs;
	const originalGlyph = glyphs[step.currentGlyph];
	const sortKeyInterval = (originalGlyph.sortKeyInterval as int64) / glyphCount;
	let runningSortKey = originalGlyph.sortKey as int64;
	let lastInsert = step.currentGlyph;

	for (let substGlyphIndex = 0; substGlyphIndex < glyphCount; substGlyphIndex++) {
		const newGlyphId = m.kbU16(sequence + 2 + (substGlyphIndex as int64) * 2);
		let flags = step.generatedGlyphFlags | KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION;
		let newGlyph = step.currentGlyph;
		if (substGlyphIndex != 0) {
			newGlyph = kbInsertGlyphAfter(s.storage, lastInsert, originalGlyph);
			glyphs[newGlyph].uid = kbNextGlyphUid(s);
		} else {
			flags |= KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION;
		}

		glyphs[newGlyph].sortKey = (runningSortKey & 0xFFFFFFFF) as uint32;
		glyphs[newGlyph].sortKeyInterval = (sortKeyInterval & 0xFFFFFFFF) as uint32;
		kbGsubMutate(s, newGlyph, step.sequentialLookupIndex, newGlyphId as uint16, flags);

		lastInsert = newGlyph;
		runningSortKey += sortKeyInterval;
	}
	step.onePastLastGlyph = glyphs[lastInsert].next;
}

function pushLaterFrames(s: KbScratch, frameIndex: int32, growCount: int64): void {
	for (let otherIndex = 0; otherIndex < s.frameCount - 1; otherIndex++) {
		if (s.frames[otherIndex].startIndex > s.frames[frameIndex].startIndex) {
			s.frames[otherIndex].startIndex =
				((s.frames[otherIndex].startIndex as int64 + growCount) & 0xFFFF) as uint32;
		}
	}
}

export function substituteMultiple(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): void {
	const sequence = kbGetSequence(m, step.subtable, step.coverIndex);
	const glyphCount = m.kbU16(sequence);
	step.result |= KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION;

	if (step.checkOnly) {
		if (glyphCount > 1) {
			step.result |= KB_SUBSTITUTION_RESULT_FLAG_TRIED_TO_INSERT_WHILE_CHECK_ONLY;
		}
		return;
	}

	if (glyphCount != 0) {
		step.insertSequence(s, m, sequence, glyphCount);
	} else {
		kbFreeGlyph(s, step.currentGlyph);
	}
	step.onePastLastGlyphOffset = glyphCount as int64;
	pushLaterFrames(s, step.frameIndex, (glyphCount as int64) - 1);
}
