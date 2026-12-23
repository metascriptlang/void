import { KbShapeConfig } from "../config";
import { kbDllistInsertAfter, kbDllistInsertBefore, kbDllistRemove } from "../dllist";
import {
	KB_GLYPH_SENTINEL,
	KbGlyph,
	KbGlyphStorage,
	kbInsertGlyphBefore,
} from "../glyph";
import { kbInSet64, kbSet64 } from "../inset";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION,
	KB_GLYPH_FLAG_LIGATURE,
	KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION,
	KB_GLYPH_FLAG_PREF,
	KB_GLYPH_FLAG_RPHF,
	KB_USE_STATE_s0,
	KB_USE_SYLLABIC_CLASS_BASE,
	KB_USE_SYLLABIC_CLASS_BASE_NUM,
	KB_USE_SYLLABIC_CLASS_BASE_OTHER,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_ABOVE,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_BELOW,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_ABOVE,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_BELOW,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_POST,
	KB_USE_SYLLABIC_CLASS_CONS_MED_ABOVE,
	KB_USE_SYLLABIC_CLASS_CONS_MED_BELOW,
	KB_USE_SYLLABIC_CLASS_CONS_MED_POST,
	KB_USE_SYLLABIC_CLASS_CONS_MED_PRE,
	KB_USE_SYLLABIC_CLASS_COUNT,
	KB_USE_SYLLABIC_CLASS_HALANT,
	KB_USE_SYLLABIC_CLASS_HALANT_OR_VOWEL_MODIFIER,
	KB_USE_SYLLABIC_CLASS_INVISIBLE_STACKER,
	KB_USE_SYLLABIC_CLASS_OTHER,
	KB_USE_SYLLABIC_CLASS_REPHA,
	KB_USE_SYLLABIC_CLASS_VOWEL_ABOVE,
	KB_USE_SYLLABIC_CLASS_VOWEL_BELOW,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_ABOVE,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_BELOW,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_POST,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_PRE,
	KB_USE_SYLLABIC_CLASS_VOWEL_POST,
	KB_USE_SYLLABIC_CLASS_VOWEL_PRE,
	KB_USE_SYLLABIC_CLASS_ZWNJ,
	KB_USE_TRANSITION,
} from "../shapeTables";
import { KbSyllableMachine, endOfSyllable } from "./syllables";

const USE_POST_BASE_CLASSES: uint64 = kbSet64([
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_ABOVE,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_BELOW,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_ABOVE,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_BELOW,
	KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_POST,
	KB_USE_SYLLABIC_CLASS_CONS_MED_ABOVE,
	KB_USE_SYLLABIC_CLASS_CONS_MED_BELOW,
	KB_USE_SYLLABIC_CLASS_CONS_MED_POST,
	KB_USE_SYLLABIC_CLASS_CONS_MED_PRE,
	KB_USE_SYLLABIC_CLASS_VOWEL_ABOVE,
	KB_USE_SYLLABIC_CLASS_VOWEL_BELOW,
	KB_USE_SYLLABIC_CLASS_VOWEL_POST,
	KB_USE_SYLLABIC_CLASS_VOWEL_PRE,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_ABOVE,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_BELOW,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_POST,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_PRE,
]);
const USE_HALANT_CLASSES: uint64 = kbSet64([
	KB_USE_SYLLABIC_CLASS_HALANT,
	KB_USE_SYLLABIC_CLASS_HALANT_OR_VOWEL_MODIFIER,
	KB_USE_SYLLABIC_CLASS_INVISIBLE_STACKER,
]);
const USE_BASE_CLASSES: uint64 = kbSet64([
	KB_USE_SYLLABIC_CLASS_BASE,
	KB_USE_SYLLABIC_CLASS_BASE_OTHER,
	KB_USE_SYLLABIC_CLASS_BASE_NUM,
]);
const USE_PRE_BASE_CLASSES: uint64 = kbSet64([
	KB_USE_SYLLABIC_CLASS_VOWEL_PRE,
	KB_USE_SYLLABIC_CLASS_VOWEL_MOD_PRE,
]);

const USE_PRE_BASE_VOWEL_CAPACITY: int32 = 16;

const USE_MACHINE: KbSyllableMachine = {
	name: "USE",
	classCount: KB_USE_SYLLABIC_CLASS_COUNT,
	stateCount: KB_USE_STATE_s0 as int64,
	readsUseClass: true,
};

export function useBeginCluster(s: KbScratch, start: int32): int32 {
	const glyphs = s.storage.glyphs;

	let glyph = start;
	while (
		glyph != KB_GLYPH_SENTINEL &&
		(glyphs[glyph].useClass == KB_USE_SYLLABIC_CLASS_OTHER ||
			glyphs[glyph].useClass == KB_USE_SYLLABIC_CLASS_CONS_FINAL_MOD_POST)
	) {
		glyph = glyphs[glyph].next;
	}
	if (glyph != start) {
		return glyph;
	}

	glyph = endOfSyllable(USE_MACHINE, KB_USE_TRANSITION, glyphs, start);
	if (glyph != KB_GLYPH_SENTINEL && glyphs[glyph].useClass == KB_USE_SYLLABIC_CLASS_ZWNJ) {
		glyph = glyphs[glyph].next;
	}
	s.realCluster = true;
	return glyph == start ? glyphs[start].next : glyph;
}

function isUnligatedHalant(glyphs: KbGlyph[], glyph: int32): boolean {
	return (
		(glyphs[glyph].flags & KB_GLYPH_FLAG_LIGATURE) == 0 &&
		kbInSet64(glyphs[glyph].useClass, USE_HALANT_CLASSES)
	);
}

function moveRepha(storage: KbGlyphStorage): void {
	const glyphs = storage.glyphs;
	const repha = glyphs[KB_GLYPH_SENTINEL].next;
	if (
		glyphs[repha].useClass != KB_USE_SYLLABIC_CLASS_REPHA &&
		(glyphs[repha].flags & KB_GLYPH_FLAG_RPHF) == 0
	) {
		return;
	}

	let to = glyphs[repha].next;
	while (
		to != KB_GLYPH_SENTINEL &&
		!kbInSet64(glyphs[to].useClass, USE_POST_BASE_CLASSES) &&
		!isUnligatedHalant(glyphs, to)
	) {
		to = glyphs[to].next;
	}
	kbDllistRemove(storage, repha);
	kbDllistInsertBefore(storage, repha, to);
}

function isPreBase(glyphs: KbGlyph[], glyph: int32): boolean {
	const flags = glyphs[glyph].flags;
	const startsSubstitution =
		(flags & KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION) != 0 ||
		(flags & KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION) == 0;
	return (
		startsSubstitution &&
		(kbInSet64(glyphs[glyph].useClass, USE_PRE_BASE_CLASSES) ||
			(flags & KB_GLYPH_FLAG_PREF) != 0)
	);
}

function moveAfter(storage: KbGlyphStorage, movedGlyphs: int32[], anchor: int32): void {
	let insertAfter = anchor;
	for (const moved of movedGlyphs) {
		kbDllistRemove(storage, moved);
		kbDllistInsertAfter(storage, moved, insertAfter);
		insertAfter = moved;
	}
}

export function useEndCluster(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	moveRepha(storage);

	let preBaseVowels: int32[] = [];
	let sawBase = false;
	let glyph = glyphs[KB_GLYPH_SENTINEL].prev;
	while (glyph != KB_GLYPH_SENTINEL) {
		sawBase = sawBase || kbInSet64(glyphs[glyph].useClass, USE_BASE_CLASSES);

		if (isPreBase(glyphs, glyph)) {
			if (preBaseVowels.length < USE_PRE_BASE_VOWEL_CAPACITY) {
				preBaseVowels.push(glyph);
			}
		} else if (isUnligatedHalant(glyphs, glyph)) {
			moveAfter(storage, preBaseVowels, glyph);
			preBaseVowels = [];
			sawBase = false;
		}
		glyph = glyphs[glyph].prev;
	}

	const dottedCircleInsertBefore = glyphs[KB_GLYPH_SENTINEL].next;
	moveAfter(storage, preBaseVowels, KB_GLYPH_SENTINEL);

	if (s.realCluster && !sawBase && config.dottedCircle.id != 0) {
		const dottedCircle = kbInsertGlyphBefore(
			storage,
			dottedCircleInsertBefore,
			config.dottedCircle,
		);
		glyphs[dottedCircle].userIdOrCodepointIndex =
			glyphs[dottedCircleInsertBefore].userIdOrCodepointIndex;
	}
}
