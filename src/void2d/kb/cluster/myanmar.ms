import { kbDllistReverseSublist, kbDllistSort } from "../dllist";
import { KB_GLYPH_SENTINEL, KbGlyph, KbGlyphStorage } from "../glyph";
import { kbInSet64, kbSet64 } from "../inset";
import { KbScratch } from "../scratch";
import {
	KB_INDIC_SYLLABIC_CLASS_ASAT,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_WITH_STACKER,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_MEDIAL_RA,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VARIATION_SELECTOR,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_BELOW,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE,
	KB_MYANMAR_SYLLABIC_CLASS_COUNT,
	KB_MYANMAR_SYLLABIC_STATE_COUNT,
	KB_MYANMAR_TRANSITION,
	KB_SYLLABIC_POSITION_AFTER_MAIN,
	KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_MATRA,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { KbSyllableMachine, endOfSyllable, kbSkipNonCluster } from "./syllables";

const MYANMAR_BASE_CLASSES: uint64 = kbSet64([
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_WITH_STACKER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
]);

const MYANMAR_MACHINE: KbSyllableMachine = {
	name: "Myanmar syllabic",
	classCount: KB_MYANMAR_SYLLABIC_CLASS_COUNT,
	stateCount: KB_MYANMAR_SYLLABIC_STATE_COUNT as int64,
	readsUseClass: false,
};

export function myanmarBeginCluster(s: KbScratch, start: int32): int32 {
	const glyphs = s.storage.glyphs;
	const onePastNonCluster = kbSkipNonCluster(glyphs, start, KB_MYANMAR_SYLLABIC_CLASS_COUNT);
	if (onePastNonCluster != start) {
		return onePastNonCluster;
	}

	const end = endOfSyllable(MYANMAR_MACHINE, KB_MYANMAR_TRANSITION, glyphs, start);
	s.realCluster = true;
	return end == start ? glyphs[start].next : end;
}

function findBase(glyphs: KbGlyph[], onePastReph: int32): int32 {
	const first = glyphs[KB_GLYPH_SENTINEL].next;
	if (onePastReph != first) {
		return first;
	}
	let glyph = first;
	while (
		glyph != KB_GLYPH_SENTINEL &&
		!kbInSet64(glyphs[glyph].syllabicClass, MYANMAR_BASE_CLASSES)
	) {
		glyph = glyphs[glyph].next;
	}
	return glyph;
}

// The C's SectionPosition never leaves AFTER_MAIN: its below-base arms never run and are not here.
function positionAfterBase(storage: KbGlyphStorage, base: int32): void {
	const glyphs = storage.glyphs;
	let lastPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
	let lastPreBaseMatra = KB_GLYPH_SENTINEL;
	let glyph = glyphs[base].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const next = glyphs[glyph].next;
		const classValue = glyphs[glyph].syllabicClass;
		const position: uint8 = match (classValue) {
			KB_INDIC_SYLLABIC_CLASS_MEDIAL_RA => KB_SYLLABIC_POSITION_PREBASE_CONSONANT,
			KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE => KB_SYLLABIC_POSITION_PREBASE_MATRA,
			KB_INDIC_SYLLABIC_CLASS_VARIATION_SELECTOR => lastPosition,
			KB_INDIC_SYLLABIC_CLASS_VOWEL_BELOW => KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT,
			_ => KB_SYLLABIC_POSITION_AFTER_MAIN,
		};
		if (classValue == KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE) {
			if (lastPreBaseMatra != KB_GLYPH_SENTINEL) {
				kbDllistReverseSublist(storage, lastPreBaseMatra, next);
			} else {
				lastPreBaseMatra = glyph;
			}
		}

		glyphs[glyph].syllabicPosition = position;
		lastPosition = position;
		glyph = next;
	}
}

export function myanmarEndCluster(s: KbScratch): void {
	if (!s.realCluster) {
		return;
	}
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const first = glyphs[KB_GLYPH_SENTINEL].next;
	const second = glyphs[first].next;
	const third = glyphs[second].next;
	const hasTwo = first != KB_GLYPH_SENTINEL && second != KB_GLYPH_SENTINEL;

	let onePastReph = first;
	if (
		hasTwo &&
		third != KB_GLYPH_SENTINEL &&
		glyphs[first].syllabicClass == KB_INDIC_SYLLABIC_CLASS_RA &&
		glyphs[second].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ASAT &&
		glyphs[third].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
	) {
		glyphs[first].syllabicPosition = KB_SYLLABIC_POSITION_AFTER_MAIN;
		glyphs[second].syllabicPosition = KB_SYLLABIC_POSITION_AFTER_MAIN;
		glyphs[third].syllabicPosition = KB_SYLLABIC_POSITION_AFTER_MAIN;
		onePastReph = glyphs[third].next;
	}

	const base = findBase(glyphs, onePastReph);
	if (base != KB_GLYPH_SENTINEL) {
		positionAfterBase(storage, base);
	}
	if (hasTwo) {
		kbDllistSort(storage, glyphs[KB_GLYPH_SENTINEL].next, KB_GLYPH_SENTINEL, true);
	}
}
