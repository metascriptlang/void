import { KbShapeConfig, kbShaperClearsMarkAdvancesInPostGposFixup } from "../config";
import { kbDllistReverseSublist } from "../dllist";
import {
	KB_GLYPH_CLASS_MARK,
	KB_GLYPH_SENTINEL,
	KbGlyph,
	kbIsDefaultIgnorable,
} from "../glyph";
import { kbSetGlyphPreserveLinksAndUserId } from "../normalize";
import { KbScratch, kbFreeGlyph } from "../scratch";
import { KB_DIRECTION_RTL } from "../shapeTables";

function offsetMarksByParentAdvance(glyphs: KbGlyph[]): void {
	let markAttachAdvanceX: int32 = 0;
	let markAttachAdvanceY: int32 = 0;

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const attach = glyphs[glyph].attachGlyph;
		if (attach != 0) {
			if ((glyphs[attach].classValue as int32) != KB_GLYPH_CLASS_MARK) {
				markAttachAdvanceX = glyphs[attach].advanceX;
				markAttachAdvanceY = glyphs[attach].advanceY;
			}
			glyphs[glyph].offsetX += markAttachAdvanceX;
			glyphs[glyph].offsetY += markAttachAdvanceY;
		}
		glyph = glyphs[glyph].next;
	}
}

export function kbPostGposFixup(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const clearMarkAdvances = kbShaperClearsMarkAdvancesInPostGposFixup(config.shaper);

	if (s.runDirection == KB_DIRECTION_RTL) {
		offsetMarksByParentAdvance(glyphs);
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
