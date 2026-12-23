import { KbShapeConfig } from "../config";
import { KB_GLYPH_CLASS_MARK, KB_GLYPH_SENTINEL } from "../glyph";
import { kbDllistReverseSublist } from "../dllist";
import { KbScratch, kbFreeGlyph } from "../scratch";
import { kbSetGlyphPreserveLinksAndUserId } from "../normalize";
import {
	KB_DIRECTION_RTL,
	KB_GLYPH_FLAG_GENERATED_BY_GSUB,
	KB_SHAPER_ARABIC,
	KB_SHAPER_DEFAULT,
	KB_SHAPER_HEBREW,
	KB_UNICODE_FLAG_DEFAULT_IGNORABLE,
} from "../shapeTables";

export function kbPostGposFixup(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const whitespace = config.whitespace;
	const clearMarkAdvances =
		config.shaper == KB_SHAPER_ARABIC ||
		config.shaper == KB_SHAPER_DEFAULT ||
		config.shaper == KB_SHAPER_HEBREW;

	if (s.runDirection == KB_DIRECTION_RTL) {
		let markAttachAdvanceX: int32 = 0;
		let markAttachAdvanceY: int32 = 0;

		let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
		while (glyph != KB_GLYPH_SENTINEL) {
			const attach = storage.glyphs[glyph].attachGlyph;
			if (attach != 0) {
				let attachAdvanceX = markAttachAdvanceX;
				let attachAdvanceY = markAttachAdvanceY;
				if (
					(storage.glyphs[attach].classValue as int32) != KB_GLYPH_CLASS_MARK
				) {
					attachAdvanceX = storage.glyphs[attach].advanceX;
					attachAdvanceY = storage.glyphs[attach].advanceY;
				}
				storage.glyphs[glyph].offsetX += attachAdvanceX;
				storage.glyphs[glyph].offsetY += attachAdvanceY;
				markAttachAdvanceX = attachAdvanceX;
				markAttachAdvanceY = attachAdvanceY;
			}
			glyph = storage.glyphs[glyph].next;
		}

		kbDllistReverseSublist(storage, KB_GLYPH_SENTINEL, KB_GLYPH_SENTINEL);
	}

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const next = storage.glyphs[glyph].next;
		let keep = false;

		if (
			(storage.glyphs[glyph].flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) == 0 &&
			(storage.glyphs[glyph].unicodeFlags &
				KB_UNICODE_FLAG_DEFAULT_IGNORABLE) !=
				0
		) {
			if (whitespace.id != 0) {
				keep = true;

				const glyphConfig = storage.glyphs[glyph].configPlusOne;
				kbSetGlyphPreserveLinksAndUserId(storage, glyph, whitespace);
				storage.glyphs[glyph].configPlusOne = glyphConfig;
			}
		} else {
			if (
				clearMarkAdvances &&
				(storage.glyphs[glyph].classValue as int32) == KB_GLYPH_CLASS_MARK
			) {
				storage.glyphs[glyph].advanceX = 0;
				storage.glyphs[glyph].advanceY = 0;
			}
			keep = true;
		}

		if (!keep) {
			kbFreeGlyph(s, glyph);
		}

		glyph = next;
	}
}
