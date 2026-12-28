import { KbShapeConfig, kbShaperClearsMarkAdvancesInPostGposFixup } from "../config";
import { kbDllistReverseSublist } from "../dllist";
import {
	KB_GLYPH_CLASS_MARK,
	KB_GLYPH_SENTINEL,
	KbGlyph,
	kbIsDefaultIgnorable,
	kbSetGlyphPreserveLinksAndUserId,
} from "../glyph";
import { KbScratch, kbFreeGlyph } from "../scratch";
import { KB_DIRECTION_RTL } from "../shapeTables";

function moveByAdvances(glyphs: KbGlyph[], mark: int32, from: int32, onePast: int32,
	sign: int32, clearMarkAdvances: boolean): void {
	let glyph = from;
	while (glyph != onePast) {
		if (!clearMarkAdvances || (glyphs[glyph].classValue as int32) != KB_GLYPH_CLASS_MARK) {
			glyphs[mark].offsetX += sign * glyphs[glyph].advanceX;
			glyphs[mark].offsetY += sign * glyphs[glyph].advanceY;
		}
		glyph = glyphs[glyph].next;
	}
}

function placeAttachedMarks(
	glyphs: KbGlyph[],
	rightToLeft: boolean,
	clearMarkAdvances: boolean,
): void {
	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const next = glyphs[glyph].next;
		const parent = glyphs[glyph].attachGlyph;
		if (parent != 0) {
			glyphs[glyph].offsetX += glyphs[parent].offsetX;
			glyphs[glyph].offsetY += glyphs[parent].offsetY;
			if (rightToLeft) {
				moveByAdvances(glyphs, glyph, glyphs[parent].next, next, 1, clearMarkAdvances);
			} else {
				moveByAdvances(glyphs, glyph, parent, glyph, -1, clearMarkAdvances);
			}
		}
		glyph = next;
	}
}

export function kbPostGposFixup(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const clearMarkAdvances = kbShaperClearsMarkAdvancesInPostGposFixup(config.shaper);

	const rightToLeft = s.runDirection == KB_DIRECTION_RTL;
	placeAttachedMarks(glyphs, rightToLeft, clearMarkAdvances);
	if (rightToLeft) {
		kbDllistReverseSublist(storage, KB_GLYPH_SENTINEL, KB_GLYPH_SENTINEL);
	}

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const next = glyphs[glyph].next;
		if (kbIsDefaultIgnorable(glyphs, glyph)) {
			if (config.whitespace.id != 0) {
				const glyphConfig = glyphs[glyph].configPlusOne;
				kbSetGlyphPreserveLinksAndUserId(storage, glyph, config.whitespace);
				glyphs[glyph].configPlusOne = glyphConfig;
			} else {
				kbFreeGlyph(s, glyph);
			}
		} else if (
			clearMarkAdvances && (glyphs[glyph].classValue as int32) == KB_GLYPH_CLASS_MARK
		) {
			glyphs[glyph].advanceX = 0;
			glyphs[glyph].advanceY = 0;
		}
		glyph = next;
	}
}
