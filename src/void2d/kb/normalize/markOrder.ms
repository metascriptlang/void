import { kbDllistSort } from "../dllist";
import { KB_GLYPH_SENTINEL } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_MCM_SEQUENCE_STATE_IN,
	KB_MCM_SEQUENCE_STATE_NONE,
	KB_MCM_SEQUENCE_STATE_OUT,
	KB_UNICODE_FLAG_MODIFIER_COMBINING_MARK,
} from "../shapeTables";

const REMAPPED_CCC_33: int32 = 27;

export function reorderMarks(s: KbScratch): void {
	const storage = s.storage;
	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const combiningClass = storage.glyphs[glyph].combiningClass;

		if (combiningClass != 0) {
			storage.glyphs[glyph].markOrdering = combiningClass;

			let sequenceGlyph = storage.glyphs[glyph].next;
			while (sequenceGlyph != KB_GLYPH_SENTINEL) {
				const sequenceGlyphCombiningClass =
					storage.glyphs[sequenceGlyph].combiningClass;
				if (sequenceGlyphCombiningClass != 0) {
					storage.glyphs[sequenceGlyph].markOrdering =
						sequenceGlyphCombiningClass;
				} else {
					break;
				}
				sequenceGlyph = storage.glyphs[sequenceGlyph].next;
			}

			let afterSequence = sequenceGlyph;
			if (afterSequence != KB_GLYPH_SENTINEL) {
				afterSequence = storage.glyphs[afterSequence].next;
			}

			kbDllistSort(storage, glyph, sequenceGlyph, false);

			glyph = afterSequence;
		} else {
			glyph = storage.glyphs[glyph].next;
		}
	}
}

export function reorderArabicMarks(s: KbScratch): void {
	const storage = s.storage;
	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		let next = storage.glyphs[glyph].next;

		if (storage.glyphs[glyph].combiningClass != 0) {
			let mcm220SequenceState = KB_MCM_SEQUENCE_STATE_NONE;
			let mcm230SequenceState = KB_MCM_SEQUENCE_STATE_NONE;

			let sequenceGlyph = glyph;
			while (sequenceGlyph != KB_GLYPH_SENTINEL) {
				const sequenceGlyphCombiningClass = storage.glyphs[sequenceGlyph]
					.combiningClass as int32;
				const sequenceGlyphFlags = storage.glyphs[sequenceGlyph].unicodeFlags;

				let markOrdering: uint8 = 3;

				match (sequenceGlyphCombiningClass) {
					REMAPPED_CCC_33 => {
						markOrdering = 2;
					},
					220 => {
						mcm220SequenceState = nextMcmSequenceState(
							mcm220SequenceState,
							sequenceGlyphFlags,
						);
						if (mcm220SequenceState == KB_MCM_SEQUENCE_STATE_IN) {
							markOrdering = 0;
						}

						mcm230SequenceState = KB_MCM_SEQUENCE_STATE_NONE;
					},
					230 => {
						mcm230SequenceState = nextMcmSequenceState(
							mcm230SequenceState,
							sequenceGlyphFlags,
						);
						if (mcm230SequenceState == KB_MCM_SEQUENCE_STATE_IN) {
							markOrdering = 1;
						}
					},
					0 => {
						break;
					},
					_ => {
						mcm220SequenceState = KB_MCM_SEQUENCE_STATE_NONE;
						mcm230SequenceState = KB_MCM_SEQUENCE_STATE_NONE;
					},
				};

				storage.glyphs[sequenceGlyph].markOrdering = markOrdering;
				sequenceGlyph = storage.glyphs[sequenceGlyph].next;
			}

			kbDllistSort(storage, glyph, sequenceGlyph, false);

			next = sequenceGlyph;
		}

		glyph = next;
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
