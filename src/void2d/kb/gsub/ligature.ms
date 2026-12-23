import { kbGetLigature, kbGetLigatureSet } from "../access";
import { kbU16 } from "../blob";
import { KB_GLYPH_CLASS_MARK, KB_GLYPH_SENTINEL, KbGlyph } from "../glyph";
import { kbSkipGlyph } from "../match";
import { KbScratch, kbFreeGlyph, kbNextGlyphUid } from "../scratch";
import {
	KB_GLYPH_FLAG_LIGATURE,
	KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION,
	KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION,
} from "../shapeTables";
import { KbGsubStep, mutateCurrent } from "./step";

struct KbLigature {
	offset: int64;
	componentCount: int32;
	uid: int32;
}

struct KbComponentCounts {
	cursor: int32;
	freedCount: int64;
	previousUid: int32;
	previousCount: int32;
	runningCount: int32;
}

function componentCountAt(glyphs: KbGlyph[], at: int32): int32 {
	const count = glyphs[at].ligatureComponentCount as int32;
	return count == 0 ? 1 : count;
}

function componentId(m: Readonly<Span<uint8>>, ligature: int64, matchedCount: int32): int32 {
	return m.kbU16(ligature + 4 + ((matchedCount - 1) as int64) * 2);
}

function ligatureMatches(
	step: Readonly<KbGsubStep>,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	ligature: int64,
	componentCount: int32,
): boolean {
	const glyphs = s.storage.glyphs;
	let matchingGlyphCount = 1;
	let cursor = glyphs[step.currentGlyph].next;
	while (cursor != KB_GLYPH_SENTINEL && matchingGlyphCount < componentCount) {
		if ((glyphs[cursor].id as int32) == componentId(m, ligature, matchingGlyphCount)) {
			matchingGlyphCount += 1;
		} else if (!kbSkipGlyph(s, cursor, step.lookup, step.regularSkipFlags)) {
			break;
		}
		cursor = glyphs[cursor].next;
	}
	return matchingGlyphCount == componentCount;
}

function absorbComponents(
	step: Readonly<KbGsubStep>,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	ligature: Readonly<KbLigature>,
): KbComponentCounts {
	const glyphs = s.storage.glyphs;
	const firstCount = componentCountAt(glyphs, step.currentGlyph);
	let counts: KbComponentCounts = {
		cursor: glyphs[step.currentGlyph].next,
		freedCount: 0,
		previousUid: glyphs[step.currentGlyph].ligatureUid as int32,
		previousCount: firstCount,
		runningCount: firstCount,
	};

	let ligatureGlyphCount = 1;
	while (counts.cursor != KB_GLYPH_SENTINEL && ligatureGlyphCount < ligature.componentCount) {
		const cursor = counts.cursor;
		const next = glyphs[cursor].next;
		if ((glyphs[cursor].id as int32) == componentId(m, ligature.offset, ligatureGlyphCount)) {
			counts.previousUid = glyphs[cursor].ligatureUid as int32;
			counts.previousCount = componentCountAt(glyphs, cursor);
			counts.runningCount += counts.previousCount;
			ligatureGlyphCount += 1;

			kbFreeGlyph(s, cursor);
			counts.freedCount += 1;
		} else if (kbSkipGlyph(s, cursor, step.lookup, step.regularSkipFlags)) {
			glyphs[cursor].ligatureComponentIndexPlusOne = ligatureGlyphCount as uint16;
			glyphs[cursor].ligatureUid = ligature.uid as uint16;
			glyphs[cursor].ligatureComponentCount = ligature.componentCount as uint16;
		} else {
			break;
		}
		counts.cursor = next;
	}
	return counts;
}

function adoptMarksOfLastComponent(
	glyphs: KbGlyph[],
	counts: Readonly<KbComponentCounts>,
	ligatureUid: int32,
): void {
	if (counts.previousUid == 0) {
		return;
	}
	const deltaComponentCount = counts.runningCount - counts.previousCount;
	let cursor = counts.cursor;
	while (cursor != KB_GLYPH_SENTINEL) {
		const componentIndexPlusOne = glyphs[cursor].ligatureComponentIndexPlusOne as int32;
		const isMarkOfLastComponent =
			(glyphs[cursor].classValue as int32) == KB_GLYPH_CLASS_MARK &&
			(glyphs[cursor].ligatureUid as int32) == counts.previousUid &&
			componentIndexPlusOne != 0;
		if (!isMarkOfLastComponent) {
			return;
		}

		const withinPrevious = Math.min(componentIndexPlusOne, counts.previousCount);
		glyphs[cursor].ligatureUid = ligatureUid as uint16;
		glyphs[cursor].ligatureComponentIndexPlusOne =
			((withinPrevious + deltaComponentCount) & 0xFFFF) as uint16;
		cursor = glyphs[cursor].next;
	}
}

function pullBackLaterFrames(s: KbScratch, frameIndex: int32, freedCount: int64): void {
	const growCount = (0 - freedCount) & 0xFFFF;
	for (let otherIndex = 0; otherIndex < s.frameCount - 1; otherIndex++) {
		if (s.frames[otherIndex].startIndex >= s.frames[frameIndex].startIndex) {
			s.frames[otherIndex].startIndex =
				((s.frames[otherIndex].startIndex as int64 + growCount) & 0xFFFFFFFF) as uint32;
		}
	}
}

function formLigature(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	offset: int64,
	componentCount: int32,
): void {
	const glyphs = s.storage.glyphs;
	const current = step.currentGlyph;
	const ligature: KbLigature = { offset, componentCount, uid: kbNextGlyphUid(s) as int32 };

	const counts = absorbComponents(step, s, m, ligature);
	step.onePastLastGlyph = glyphs[current].next;
	adoptMarksOfLastComponent(glyphs, counts, ligature.uid);
	pullBackLaterFrames(s, step.frameIndex, counts.freedCount);

	step.mutateCurrent(s, m.kbU16(offset), KB_GLYPH_FLAG_LIGATURE);
	glyphs[current].uid = ligature.uid as uint16;
	glyphs[current].ligatureUid = ligature.uid as uint16;
	glyphs[current].ligatureComponentCount = componentCount as uint16;
	glyphs[current].flags &= ~KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION;
}

export function substituteLigature(
	this ref step: KbGsubStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): void {
	const set = kbGetLigatureSet(m, step.subtable, step.coverIndex);
	const ligatureCount = m.kbU16(set);
	for (let ligatureIndex = 0; ligatureIndex < ligatureCount; ligatureIndex++) {
		const ligature = kbGetLigature(m, set, ligatureIndex);
		const componentCount = m.kbU16(ligature + 2);
		if (ligatureMatches(step, s, m, ligature, componentCount)) {
			step.result |= KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION;
			if (!step.checkOnly) {
				step.formLigature(s, m, ligature, componentCount);
			}
			return;
		}
	}
}
