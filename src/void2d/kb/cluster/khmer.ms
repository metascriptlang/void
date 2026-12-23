import { kbBoundsFail } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistInsertAfter, kbDllistRemove } from "../dllist";
import { KB_GLYPH_SENTINEL, kbInsertGlyphBefore } from "../glyph";
import { kbInSet64, kbSet64 } from "../inset";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_ABVF,
	KB_GLYPH_FLAG_BLWF,
	KB_GLYPH_FLAG_CFAR,
	KB_GLYPH_FLAG_PREF,
	KB_GLYPH_FLAG_PSTF,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_OTHER,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE,
	KB_KHMER_SYLLABIC_CLASS_COUNT,
	KB_KHMER_SYLLABIC_STATE_COUNT,
	KB_KHMER_TRANSITION,
} from "../shapeTables";
import { transition } from "./syllables";

const KHMER_CLUSTER_START_CLASSES: uint64 = kbSet64([
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
]);
const KHMER_PRE_BASE_GLYPH_CAPACITY: int32 = 3;
const KHMER_PRE_BASE_OVERFLOW =
	"Khmer syllable has more pre-base glyphs than the C buffer holds";

export function khmerBeginCluster(
	s: KbScratch,
	config: KbShapeConfig,
	start: int32,
): int32 {
	const storage = s.storage;
	const glyphs = storage.glyphs;

	let glyph = start;
	let nonCluster = false;
	while (
		glyph != KB_GLYPH_SENTINEL &&
		(glyphs[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_OTHER ||
			glyphs[glyph].syllabicClass >= KB_KHMER_SYLLABIC_CLASS_COUNT)
	) {
		glyph = glyphs[glyph].next;
		nonCluster = true;
	}

	if (nonCluster) {
		return glyph;
	}

	const stateCount = KB_KHMER_SYLLABIC_STATE_COUNT as int64;
	let state: int64 = 0;
	let firstGlyph = glyph;
	const oneBeforeSyllableGlyph = glyphs[glyph].prev;

	while (glyph != KB_GLYPH_SENTINEL && state < stateCount) {
		state =
			(transition(
				KB_KHMER_TRANSITION,
				glyphs[glyph].syllabicClass,
				KB_KHMER_SYLLABIC_CLASS_COUNT as int64,
				stateCount,
				state,
				"Khmer syllabic class outside the transition table",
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

	const onePastLastSyllableGlyph = glyph;

	if (
		config.dottedCircle.id != 0 &&
		!kbInSet64(glyphs[firstGlyph].syllabicClass, KHMER_CLUSTER_START_CLASSES)
	) {
		const newFirstGlyph = kbInsertGlyphBefore(
			storage,
			firstGlyph,
			config.dottedCircle,
		);

		glyphs[newFirstGlyph].userIdOrCodepointIndex =
			glyphs[firstGlyph].userIdOrCodepointIndex;
		firstGlyph = newFirstGlyph;
	}

	const preBaseGlyphs: int32[] = [];
	let sawHalantRa = false;
	let classes: int64 = 0;

	let addFlags: uint32 =
		KB_GLYPH_FLAG_ABVF | KB_GLYPH_FLAG_BLWF | KB_GLYPH_FLAG_PSTF;

	let lastGlyph = onePastLastSyllableGlyph;
	glyph = glyphs[onePastLastSyllableGlyph].prev;
	while (glyph != oneBeforeSyllableGlyph) {
		const classValue = glyphs[glyph].syllabicClass as int64;

		if (glyph == firstGlyph) {
			addFlags = 0;
		}

		glyphs[glyph].flags |= addFlags;

		classes = ((classes << 8) | classValue) & 0xFFFF;

		if (classValue == KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE) {
			if (preBaseGlyphs.length >= KHMER_PRE_BASE_GLYPH_CAPACITY) {
				throw kbBoundsFail(
					KHMER_PRE_BASE_OVERFLOW,
					preBaseGlyphs.length as int64,
				);
			}
			preBaseGlyphs.push(glyph);
		} else if (
			!sawHalantRa &&
			classes ==
				((KB_INDIC_SYLLABIC_CLASS_HALANT as int64) |
					((KB_INDIC_SYLLABIC_CLASS_RA as int64) << 8))
		) {
			glyphs[glyph].flags |= KB_GLYPH_FLAG_PREF;
			glyphs[lastGlyph].flags |= KB_GLYPH_FLAG_PREF;

			if (preBaseGlyphs.length + 2 > KHMER_PRE_BASE_GLYPH_CAPACITY) {
				throw kbBoundsFail(
					KHMER_PRE_BASE_OVERFLOW,
					preBaseGlyphs.length as int64,
				);
			}
			preBaseGlyphs.push(glyph);
			preBaseGlyphs.push(lastGlyph);

			let postRaGlyph = glyphs[lastGlyph].next;
			while (postRaGlyph != onePastLastSyllableGlyph) {
				glyphs[postRaGlyph].flags |= KB_GLYPH_FLAG_CFAR;
				postRaGlyph = glyphs[postRaGlyph].next;
			}

			sawHalantRa = true;
		}

		lastGlyph = glyph;
		glyph = glyphs[glyph].prev;
	}

	while (preBaseGlyphs.length > 0) {
		const preBaseGlyph = preBaseGlyphs.pop() as int32;
		kbDllistRemove(storage, preBaseGlyph);
		kbDllistInsertAfter(storage, preBaseGlyph, oneBeforeSyllableGlyph);
	}

	return onePastLastSyllableGlyph;
}
