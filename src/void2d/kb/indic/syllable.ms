import { kbBoundsFail } from "../blob";
import { KB_GLYPH_SENTINEL, KB_NO_GLYPH, KbGlyph } from "../glyph";
import { kbInSet32, kbSet32 } from "../inset";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_RPHF,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_COUNT,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_SYMBOL,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_STATE_COUNT,
	KB_INDIC_TRANSITION,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { JOINER_CLASSES } from "./classes";

const MATRA_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
]);
const BROKEN_CLEARING_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_SYMBOL,
]);

export struct KbSyllable {
	firstGlyphs: int32[3];
	glyphCount: int64;
	broken: boolean;
	oneBefore: int32;
	onePastLast: int32;
	rephFlags: uint32;
	rephGlyphCount: int32;
	onePastReph: int32;
	base: int32;
	lastConsonant: int32;
	lastConsonantPosition: int32;
}

function indicTransition(classValue: int64, state: int64): int64 {
	const row = classValue * (KB_INDIC_SYLLABIC_STATE_COUNT as int64);
	return KB_INDIC_TRANSITION[(row + state) as int32] as int64;
}

function joinersAfterMatra(g: KbGlyph[], onePastLast: int32, glyphCount: int64): int64 {
	let count: int64 = 0;
	let glyph = g[onePastLast].prev;
	while (count < glyphCount && kbInSet32(g[glyph].syllabicClass, JOINER_CLASSES)) {
		count += 1;
		glyph = g[glyph].prev;
	}
	return count < glyphCount && kbInSet32(g[glyph].syllabicClass, MATRA_CLASSES) ? count : 0;
}

export function scanSyllable(s: KbScratch, start: int32): KbSyllable {
	const g = s.storage.glyphs;
	const stateCount = KB_INDIC_SYLLABIC_STATE_COUNT as int64;
	let firstGlyphs: int32[3] = [KB_NO_GLYPH, KB_NO_GLYPH, KB_NO_GLYPH];

	let glyph = start;
	let glyphCount: int64 = 0;
	let state: int64 = 0;
	let broken: uint64 = 1;
	let brokenState: uint64 = 0;

	while (glyph != KB_GLYPH_SENTINEL && state < stateCount) {
		const classValue = g[glyph].syllabicClass as int64;
		if (classValue >= (KB_INDIC_SYLLABIC_CLASS_COUNT as int64)) {
			break;
		}

		if (kbInSet32(classValue, BROKEN_CLEARING_CLASSES)) {
			broken = 0;
		}
		brokenState = (brokenState << 1) | broken;

		if (glyphCount < 3) {
			firstGlyphs[glyphCount as int32] = glyph;
		}

		state = indicTransition(classValue, state) - 1;
		if (state < 0) {
			throw kbBoundsFail("Indic transition table produced state zero", classValue);
		}
		glyph = g[glyph].next;
		glyphCount += 1;
	}

	if (state > stateCount) {
		const back = state - stateCount;
		glyphCount -= back;
		brokenState = brokenState >> ((back & 63) as uint64);

		for (let step: int64 = 0; step < back; step++) {
			glyph = g[glyph].prev;
		}

		if (glyphCount < 0) {
			throw kbBoundsFail("Indic syllable backtracked past its first glyph", glyphCount);
		}
		if (glyphCount == 0) {
			glyphCount = 1;
		}
	}

	const joiners = joinersAfterMatra(g, glyph, glyphCount);
	glyphCount -= joiners;
	brokenState = brokenState >> (joiners as uint64);
	for (let step: int64 = 0; step < joiners; step++) {
		glyph = g[glyph].prev;
	}

	const loneJoiner = glyphCount == 1 &&
		kbInSet32(g[firstGlyphs[0]].syllabicClass, JOINER_CLASSES);

	return {
		firstGlyphs,
		glyphCount,
		broken: !loneJoiner && (brokenState & 1) != 0,
		oneBefore: g[firstGlyphs[0]].prev,
		onePastLast: glyph,
		rephFlags: KB_GLYPH_FLAG_RPHF,
		rephGlyphCount: 0,
		onePastReph: firstGlyphs[0],
		base: glyph,
		lastConsonant: KB_NO_GLYPH,
		lastConsonantPosition: KB_SYLLABIC_POSITION_SYLLABLE_BASE,
	};
}
