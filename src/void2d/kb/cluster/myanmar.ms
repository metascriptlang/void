import { kbDllistReverseSublist, kbDllistSort } from "../dllist";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { kbInSet64, kbSet64 } from "../inset";
import { KbScratch } from "../scratch";
import {
	KB_INDIC_SYLLABIC_CLASS_ASAT,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_WITH_STACKER,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_MEDIAL_RA,
	KB_INDIC_SYLLABIC_CLASS_OTHER,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VARIATION_SELECTOR,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_BELOW,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE,
	KB_MYANMAR_SYLLABIC_CLASS_COUNT,
	KB_MYANMAR_SYLLABIC_STATE_COUNT,
	KB_MYANMAR_TRANSITION,
	KB_SYLLABIC_POSITION_AFTER_MAIN,
	KB_SYLLABIC_POSITION_AFTER_SUBJOINED,
	KB_SYLLABIC_POSITION_BEFORE_SUBJOINED,
	KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_MATRA,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { transition } from "./syllables";

const MYANMAR_BASE_CLASSES: uint64 = kbSet64([
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_WITH_STACKER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
]);

export function myanmarBeginCluster(s: KbScratch, start: int32): int32 {
	const glyphs = s.storage.glyphs;

	let glyph = start;
	let nonCluster = false;
	while (
		glyph != KB_GLYPH_SENTINEL &&
		(glyphs[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_OTHER ||
			glyphs[glyph].syllabicClass >= KB_MYANMAR_SYLLABIC_CLASS_COUNT)
	) {
		nonCluster = true;
		glyph = glyphs[glyph].next;
	}

	if (!nonCluster) {
		const stateCount = KB_MYANMAR_SYLLABIC_STATE_COUNT as int64;
		let state: int64 = 0;
		const firstGlyph = glyph;
		while (glyph != KB_GLYPH_SENTINEL && state < stateCount) {
			state =
				(transition(
					KB_MYANMAR_TRANSITION,
					glyphs[glyph].syllabicClass,
					KB_MYANMAR_SYLLABIC_CLASS_COUNT as int64,
					stateCount,
					state,
					"Myanmar syllabic class outside the transition table",
				) -
					1) &
				0xFF;

			glyph = glyphs[glyph].next;
		}

		if (state >= stateCount) {
			glyph = glyphs[glyph].prev;
		}
		if (glyph == firstGlyph) {
			glyph = glyphs[glyph].next;
		}

		s.realCluster = true;
	}

	return glyph;
}

export function myanmarEndCluster(s: KbScratch): void {
	if (!s.realCluster) {
		return;
	}

	const storage = s.storage;
	const glyphs = storage.glyphs;

	let baseGlyph = KB_GLYPH_SENTINEL;
	const first = glyphs[baseGlyph].next;
	const second = glyphs[first].next;
	const third = glyphs[second].next;
	let onePastReph = first;

	let minimumGlyphCount = 0;

	if (first != KB_GLYPH_SENTINEL) {
		minimumGlyphCount += 1;

		if (second != KB_GLYPH_SENTINEL) {
			minimumGlyphCount += 1;

			if (third != KB_GLYPH_SENTINEL) {
				minimumGlyphCount += 1;
			}
		}
	}

	if (
		minimumGlyphCount == 3 &&
		glyphs[first].syllabicClass == KB_INDIC_SYLLABIC_CLASS_RA &&
		glyphs[second].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ASAT &&
		glyphs[third].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
	) {
		glyphs[first].syllabicPosition = KB_SYLLABIC_POSITION_AFTER_MAIN;
		glyphs[second].syllabicPosition = KB_SYLLABIC_POSITION_AFTER_MAIN;
		glyphs[third].syllabicPosition = KB_SYLLABIC_POSITION_AFTER_MAIN;

		onePastReph = glyphs[third].next;
		baseGlyph = first;
	}

	let glyph = onePastReph;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (
			baseGlyph == KB_GLYPH_SENTINEL &&
			kbInSet64(glyphs[glyph].syllabicClass, MYANMAR_BASE_CLASSES)
		) {
			baseGlyph = glyph;

			break;
		}
		glyph = glyphs[glyph].next;
	}

	if (baseGlyph == KB_GLYPH_SENTINEL && onePastReph != first) {
		baseGlyph = first;
	}

	if (baseGlyph != KB_GLYPH_SENTINEL) {
		let lastPosition: int32 = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
		let sectionPosition: int32 = KB_SYLLABIC_POSITION_AFTER_MAIN;
		let lastPreBaseMatra = KB_GLYPH_SENTINEL;
		glyph = glyphs[baseGlyph].next;
		while (glyph != KB_GLYPH_SENTINEL) {
			const next = glyphs[glyph].next;
			let position = sectionPosition;
			const classValue = glyphs[glyph].syllabicClass;

			match (classValue) {
				KB_INDIC_SYLLABIC_CLASS_MEDIAL_RA => {
					position = KB_SYLLABIC_POSITION_PREBASE_CONSONANT;
				},
				KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE => {
					position = KB_SYLLABIC_POSITION_PREBASE_MATRA;

					if (lastPreBaseMatra != KB_GLYPH_SENTINEL) {
						kbDllistReverseSublist(
							storage,
							lastPreBaseMatra,
							glyphs[glyph].next,
						);
					} else {
						lastPreBaseMatra = glyph;
					}
				},
				KB_INDIC_SYLLABIC_CLASS_VARIATION_SELECTOR => {
					position = lastPosition;
				},
				KB_INDIC_SYLLABIC_CLASS_VOWEL_BELOW => {
					if (position == KB_SYLLABIC_POSITION_AFTER_MAIN) {
						position = KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT;
					} else if (position == KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT) {
						position = sectionPosition;
					}
				},
				KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN => {
					if (position == KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT) {
						position = KB_SYLLABIC_POSITION_BEFORE_SUBJOINED;
					}
				},
				_ => {
				},
			};

			if (
				sectionPosition == KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT &&
				glyphs[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN
			) {
				sectionPosition = KB_SYLLABIC_POSITION_AFTER_SUBJOINED;
				position = sectionPosition;
			}

			glyphs[glyph].syllabicPosition = position as uint8;
			lastPosition = position;
			glyph = next;
		}
	}

	if (minimumGlyphCount > 1) {
		kbDllistSort(
			storage,
			glyphs[KB_GLYPH_SENTINEL].next,
			KB_GLYPH_SENTINEL,
			true,
		);
	}
}
