import { kbDllistSort } from "../dllist";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_MCM_SEQUENCE_STATE_IN,
	KB_MCM_SEQUENCE_STATE_NONE,
	KB_MCM_SEQUENCE_STATE_OUT,
	KB_UNICODE_FLAG_MODIFIER_COMBINING_MARK,
} from "../shapeTables";

const REMAPPED_CCC_33: uint8 = 27;

export function reorderMarks(s: KbScratch): void {
	const glyphs = s.storage.glyphs;
	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const first = glyph;
		while (glyph != KB_GLYPH_SENTINEL && glyphs[glyph].combiningClass != 0) {
			glyphs[glyph].markOrdering = glyphs[glyph].combiningClass;
			glyph = glyphs[glyph].next;
		}
		if (glyph != first) {
			kbDllistSort(s.storage, first, glyph, false);
		}
		if (glyph != KB_GLYPH_SENTINEL) {
			glyph = glyphs[glyph].next;
		}
	}
}

function nextMcmSequenceState(state: uint32, unicodeFlags: uint8): uint32 {
	if ((unicodeFlags & KB_UNICODE_FLAG_MODIFIER_COMBINING_MARK) == 0) {
		return KB_MCM_SEQUENCE_STATE_OUT;
	}
	return state == KB_MCM_SEQUENCE_STATE_OUT
		? KB_MCM_SEQUENCE_STATE_OUT
		: KB_MCM_SEQUENCE_STATE_IN;
}

struct KbMcmStates {
	mcm220: uint32;
	mcm230: uint32;
}

function arabicMarkOrdering(
	this ref states: KbMcmStates,
	combiningClass: uint8,
	unicodeFlags: uint8,
): uint8 {
	match (combiningClass) {
		REMAPPED_CCC_33 => {
			return 2;
		},
		220 => {
			states.mcm220 = nextMcmSequenceState(states.mcm220, unicodeFlags);
			states.mcm230 = KB_MCM_SEQUENCE_STATE_NONE;
			return states.mcm220 == KB_MCM_SEQUENCE_STATE_IN ? 0 : 3;
		},
		230 => {
			states.mcm230 = nextMcmSequenceState(states.mcm230, unicodeFlags);
			return states.mcm230 == KB_MCM_SEQUENCE_STATE_IN ? 1 : 3;
		},
		_ => {
			states.mcm220 = KB_MCM_SEQUENCE_STATE_NONE;
			states.mcm230 = KB_MCM_SEQUENCE_STATE_NONE;
			return 3;
		},
	};
}

export function reorderArabicMarks(s: KbScratch): void {
	const glyphs = s.storage.glyphs;
	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const first = glyph;
		let states: KbMcmStates = {
			mcm220: KB_MCM_SEQUENCE_STATE_NONE,
			mcm230: KB_MCM_SEQUENCE_STATE_NONE,
		};
		while (glyph != KB_GLYPH_SENTINEL && glyphs[glyph].combiningClass != 0) {
			glyphs[glyph].markOrdering = states.arabicMarkOrdering(
				glyphs[glyph].combiningClass,
				glyphs[glyph].unicodeFlags,
			);
			glyph = glyphs[glyph].next;
		}
		if (glyph != first) {
			kbDllistSort(s.storage, first, glyph, false);
		} else {
			glyph = glyphs[glyph].next;
		}
	}
}
