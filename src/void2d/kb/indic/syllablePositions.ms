import { kbDllistSwap } from "../dllist";
import { KB_NO_GLYPH, KbGlyph, KbGlyphStorage } from "../glyph";
import { kbInSet32, kbInSet64, kbSet32, kbSet64 } from "../inset";
import {
	KB_INDIC_SYLLABIC_CLASS_COUNT,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_SYLLABLE_MODIFIER,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
	KB_INDIC_SYLLABIC_CLASS_ZWJ,
	KB_INDIC_SYLLABIC_CLASS_ZWNJ,
	KB_SYLLABIC_POSITION_PREBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_MATRA,
	KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { CONSONANT_CLASSES } from "./classes";
import { KbSyllable } from "./syllable";

const HALANT_OR_VEDIC_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
]);
const BASE_INHERITING_CLASSES: uint64 = kbSet64([
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_ZWJ,
	KB_INDIC_SYLLABIC_CLASS_ZWNJ,
]);

export function positionReph(this ref syllable: KbSyllable, g: KbGlyph[]): void {
	const firstGlyph = syllable.firstGlyphs[0];
	if (syllable.onePastReph == firstGlyph) {
		return;
	}
	let rephPosition: int32 = KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH;
	let flags = syllable.rephFlags;
	if (syllable.base == syllable.onePastLast) {
		rephPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
		flags = 0;

		syllable.onePastReph = firstGlyph;
		syllable.base = firstGlyph;
	}

	for (let rephIndex = 0; rephIndex < syllable.rephGlyphCount; rephIndex++) {
		const rephGlyph = syllable.firstGlyphs[rephIndex];
		g[rephGlyph].syllabicPosition = rephPosition as uint8;
		g[rephGlyph].flags |= flags;
	}
}

export function positionBase(this ref syllable: KbSyllable, g: KbGlyph[]): void {
	if (syllable.base == syllable.onePastLast) {
		return;
	}
	g[syllable.base].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

	if (syllable.lastConsonant == KB_NO_GLYPH) {
		syllable.lastConsonant = syllable.base;
	}
}

export function moveNuktasBeforeHalants(this syllable: KbSyllable, storage: KbGlyphStorage): void {
	const g = storage.glyphs;
	let glyph = g[syllable.onePastLast].prev;
	while (glyph != syllable.oneBefore) {
		let prev = g[glyph].prev;
		if (g[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_NUKTA) {
			while (
				prev != syllable.oneBefore &&
				kbInSet32(g[prev].syllabicClass, HALANT_OR_VEDIC_CLASSES)
			) {
				const nextPrev = g[prev].prev;

				kbDllistSwap(storage, prev, g[prev].next);

				prev = nextPrev;
			}
		}
		glyph = prev;
	}
}

// The low nibble orders the left matras backwards until the sort; narrowPositions drops it.
export function widenPositions(this syllable: KbSyllable, g: KbGlyph[]): void {
	const leftMatra = (KB_SYLLABIC_POSITION_PREBASE_MATRA as int64) << 4;
	let leftMatraCount: int64 = 0;

	let glyph = g[syllable.oneBefore].next;
	while (glyph != syllable.onePastLast) {
		let syllabicPosition = (g[glyph].syllabicPosition as int64) << 4;

		if (syllabicPosition == leftMatra) {
			syllabicPosition += (15 - leftMatraCount) & 0xF;
			leftMatraCount += 1;
		}

		g[glyph].syllabicPosition = (syllabicPosition & 0xFF) as uint8;
		glyph = g[glyph].next;
	}
}

export function narrowPositions(this syllable: KbSyllable, g: KbGlyph[]): void {
	let glyph = g[syllable.oneBefore].next;
	while (glyph != syllable.onePastLast) {
		g[glyph].syllabicPosition = g[glyph].syllabicPosition >> 4;
		glyph = g[glyph].next;
	}
}

struct KbAttachRange {
	at: int32;
	end: int32;
	position: int32;
	lastPositionThatWasNotPreBaseMatra: int32;
	lastClass: int32;
}

function attachRangeFrom(at: int32, end: int32, position: int32): KbAttachRange {
	return {
		at,
		end,
		position,
		lastPositionThatWasNotPreBaseMatra: position,
		lastClass: KB_INDIC_SYLLABIC_CLASS_COUNT,
	};
}

function attachNext(this ref range: KbAttachRange, g: KbGlyph[]): void {
	const glyph = range.at;
	if (glyph == range.end) {
		return;
	}

	const classValue = g[glyph].syllabicClass as int32;
	if (kbInSet32(classValue, CONSONANT_CLASSES)) {
		range.position = (KB_SYLLABIC_POSITION_PREBASE_CONSONANT as int32) << 4;
		g[glyph].syllabicPosition = range.position as uint8;
	} else if (
		classValue == KB_INDIC_SYLLABIC_CLASS_MATRA_POST ||
		classValue == KB_INDIC_SYLLABIC_CLASS_MATRA
	) {
		if (
			classValue == KB_INDIC_SYLLABIC_CLASS_MATRA_POST &&
			range.lastClass == KB_INDIC_SYLLABIC_CLASS_SYLLABLE_MODIFIER
		) {
			g[g[glyph].prev].syllabicPosition = g[glyph].syllabicPosition;
		}

		range.position = g[glyph].syllabicPosition as int32;
		if (range.position >> 4 != KB_SYLLABIC_POSITION_PREBASE_MATRA) {
			range.lastPositionThatWasNotPreBaseMatra = range.position;
		}
	} else if (classValue == KB_INDIC_SYLLABIC_CLASS_HALANT) {
		g[glyph].syllabicPosition = (
			range.position >> 4 == KB_SYLLABIC_POSITION_PREBASE_MATRA
				? range.lastPositionThatWasNotPreBaseMatra
				: range.position
		) as uint8;
	} else if (
		classValue == KB_INDIC_SYLLABIC_CLASS_NUKTA ||
		classValue == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
		classValue == KB_INDIC_SYLLABIC_CLASS_ZWNJ
	) {
		g[glyph].syllabicPosition = range.position as uint8;
	}

	range.lastClass = classValue;
	range.at = g[glyph].next;
}

export function attachToTheRight(this syllable: KbSyllable, g: KbGlyph[]): void {
	const afterLastConsonant =
		syllable.lastConsonant != KB_NO_GLYPH
			? g[syllable.lastConsonant].next
			: syllable.onePastLast;
	let preBase = attachRangeFrom(
		syllable.onePastReph,
		syllable.base,
		(KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH as int32) << 4,
	);
	let postConsonant = attachRangeFrom(
		afterLastConsonant,
		syllable.onePastLast,
		(syllable.lastConsonantPosition << 4) & 0xFF,
	);

	while (preBase.at != preBase.end || postConsonant.at != postConsonant.end) {
		preBase.attachNext(g);
		postConsonant.attachNext(g);
	}
}

export function inheritBasePosition(this syllable: KbSyllable, g: KbGlyph[]): void {
	if (syllable.base == syllable.onePastLast) {
		return;
	}
	g[syllable.base].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

	let next = g[syllable.base].next;
	while (
		next != syllable.onePastLast &&
		g[next].syllabicPosition < KB_SYLLABIC_POSITION_SYLLABLE_BASE &&
		kbInSet64(g[next].syllabicClass, BASE_INHERITING_CLASSES)
	) {
		g[next].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
		next = g[next].next;
	}
}
