import { KbShapeConfig } from "../config";
import {
	KB_GLYPH_SENTINEL,
	KB_NO_GLYPH,
	kbInsertGlyphBefore,
	kbSetGlyphPreserveLinksAndUserId,
} from "../glyph";
import { KbScratch } from "../scratch";

function isAboveBaseThaiLaoMark(codepoint: uint32): boolean {
	return (
		codepoint == 0xE31 ||
		(codepoint >= 0xE34 && codepoint <= 0xE37) ||
		codepoint == 0xE3B ||
		(codepoint >= 0xE47 && codepoint <= 0xE4E) ||
		codepoint == 0xEB1 ||
		(codepoint >= 0xEB4 && codepoint <= 0xEB7) ||
		codepoint == 0xEBB ||
		(codepoint >= 0xEC7 && codepoint <= 0xECE)
	);
}

export function decomposeSaraAms(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	let aboveBaseGlyph: int32 = KB_NO_GLYPH;

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const codepoint = storage.glyphs[glyph].codepoint;

		if (codepoint == 0xE33 || codepoint == 0xEB3) {
			if (aboveBaseGlyph == KB_NO_GLYPH) {
				aboveBaseGlyph = glyph;
			}

			const newGlyph = kbInsertGlyphBefore(
				storage,
				aboveBaseGlyph,
				config.nikhahit,
			);

			const glyphConfig = storage.glyphs[glyph].configPlusOne;

			storage.glyphs[newGlyph].userIdOrCodepointIndex =
				storage.glyphs[glyph].userIdOrCodepointIndex;
			storage.glyphs[newGlyph].configPlusOne = glyphConfig;

			kbSetGlyphPreserveLinksAndUserId(storage, glyph, config.saraAa);
			storage.glyphs[glyph].configPlusOne = glyphConfig;

			aboveBaseGlyph = KB_NO_GLYPH;
		} else if (isAboveBaseThaiLaoMark(codepoint)) {
			if (aboveBaseGlyph == KB_NO_GLYPH) {
				aboveBaseGlyph = glyph;
			}
		} else {
			aboveBaseGlyph = KB_NO_GLYPH;
		}
		glyph = storage.glyphs[glyph].next;
	}
}
