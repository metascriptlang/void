import { kbBoundsFail } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistInsertAfter, kbDllistRemove } from "../dllist";
import { KbGlyph, kbInsertGlyphBefore } from "../glyph";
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
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE,
	KB_KHMER_SYLLABIC_CLASS_COUNT,
	KB_KHMER_SYLLABIC_STATE_COUNT,
	KB_KHMER_TRANSITION,
} from "../shapeTables";
import { KbSyllableMachine, endOfSyllable, kbSkipNonCluster } from "./syllables";

const KHMER_CLUSTER_START_CLASSES: uint64 = kbSet64([
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
]);
const KHMER_PRE_BASE_GLYPH_CAPACITY: int32 = 3;

const KHMER_MACHINE: KbSyllableMachine = {
	name: "Khmer syllabic",
	classCount: KB_KHMER_SYLLABIC_CLASS_COUNT,
	stateCount: KB_KHMER_SYLLABIC_STATE_COUNT as int64,
	readsUseClass: false,
};

function pushPreBase(preBaseGlyphs: int32[], glyph: int32): void {
	if (preBaseGlyphs.length >= KHMER_PRE_BASE_GLYPH_CAPACITY) {
		throw kbBoundsFail(
			"Khmer syllable has more pre-base glyphs than the C buffer holds",
			preBaseGlyphs.length as int64,
		);
	}
	preBaseGlyphs.push(glyph);
}

function flagSyllable(
	glyphs: KbGlyph[],
	first: int32,
	oneBefore: int32,
	onePastLast: int32,
): int32[] {
	const preBaseGlyphs: int32[] = [];
	let sawHalantRa = false;
	let lastClass: int32 = 0;
	let addFlags: uint32 = KB_GLYPH_FLAG_ABVF | KB_GLYPH_FLAG_BLWF | KB_GLYPH_FLAG_PSTF;

	let lastGlyph = onePastLast;
	let glyph = glyphs[onePastLast].prev;
	while (glyph != oneBefore) {
		const classValue = glyphs[glyph].syllabicClass as int32;
		if (glyph == first) {
			addFlags = 0;
		}
		glyphs[glyph].flags |= addFlags;

		if (classValue == KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE) {
			pushPreBase(preBaseGlyphs, glyph);
		} else if (
			!sawHalantRa &&
			classValue == KB_INDIC_SYLLABIC_CLASS_HALANT &&
			lastClass == KB_INDIC_SYLLABIC_CLASS_RA
		) {
			glyphs[glyph].flags |= KB_GLYPH_FLAG_PREF;
			glyphs[lastGlyph].flags |= KB_GLYPH_FLAG_PREF;
			pushPreBase(preBaseGlyphs, glyph);
			pushPreBase(preBaseGlyphs, lastGlyph);

			let postRaGlyph = glyphs[lastGlyph].next;
			while (postRaGlyph != onePastLast) {
				glyphs[postRaGlyph].flags |= KB_GLYPH_FLAG_CFAR;
				postRaGlyph = glyphs[postRaGlyph].next;
			}
			sawHalantRa = true;
		}

		lastClass = classValue;
		lastGlyph = glyph;
		glyph = glyphs[glyph].prev;
	}
	return preBaseGlyphs;
}

export function khmerBeginCluster(
	s: KbScratch,
	config: KbShapeConfig,
	start: int32,
): int32 {
	const storage = s.storage;
	const glyphs = storage.glyphs;

	const onePastNonCluster = kbSkipNonCluster(glyphs, start, KB_KHMER_SYLLABIC_CLASS_COUNT);
	if (onePastNonCluster != start) {
		return onePastNonCluster;
	}

	const oneBefore = glyphs[start].prev;
	let onePastLast = endOfSyllable(KHMER_MACHINE, KB_KHMER_TRANSITION, glyphs, start);
	if (onePastLast == start) {
		onePastLast = glyphs[start].next;
	}

	let first = start;
	if (
		config.dottedCircle.id != 0 &&
		!kbInSet64(glyphs[start].syllabicClass, KHMER_CLUSTER_START_CLASSES)
	) {
		first = kbInsertGlyphBefore(storage, start, config.dottedCircle);
		glyphs[first].userIdOrCodepointIndex = glyphs[start].userIdOrCodepointIndex;
	}

	const preBaseGlyphs = flagSyllable(glyphs, first, oneBefore, onePastLast);
	for (let index = preBaseGlyphs.length - 1; index >= 0; index--) {
		kbDllistRemove(storage, preBaseGlyphs[index]);
		kbDllistInsertAfter(storage, preBaseGlyphs[index], oneBefore);
	}
	return onePastLast;
}
