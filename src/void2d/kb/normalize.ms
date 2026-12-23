import { KbShapeConfig } from "./config";
import { KB_GLYPH_SENTINEL, kbInsertGlyphBefore } from "./glyph";
import { KbScratch } from "./scratch";
import {
	KB_SCRIPT_ARABIC,
	KB_SCRIPT_LAO,
	KB_SCRIPT_THAI,
	kbInvalidIndicCluster,
} from "./shapeTables";
import { decompose } from "./normalize/decompose";
import { recompose } from "./normalize/recompose";
import { reorderMarks, reorderArabicMarks } from "./normalize/markOrder";
import { decomposeSaraAms } from "./normalize/saraAm";
export { kbNormalizeHangul } from "./normalize/hangul";
export { kbFlagJoiningLetters } from "./normalize/joiningLetters";

export function kbPreNormalizeDottedCircles(
	s: KbScratch,
	config: KbShapeConfig,
): void {
	const storage = s.storage;
	let codepoints: uint64 = 0;
	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const newCodepoint = (storage.glyphs[glyph].codepoint & 0x1FFFFF) as uint64;
		codepoints = (codepoints << 21) | newCodepoint;

		if (kbInvalidIndicCluster(codepoints)) {
			kbInsertGlyphBefore(storage, glyph, config.dottedCircle);
		}
		glyph = storage.glyphs[glyph].next;
	}
}

export function kbNormalize(s: KbScratch, config: KbShapeConfig): void {
	decompose(s, config);
	recompose(s, config);
	reorderMarks(s);

	match (config.script) {
		KB_SCRIPT_ARABIC => {
			reorderArabicMarks(s);
		},
		KB_SCRIPT_THAI | KB_SCRIPT_LAO => {
			decomposeSaraAms(s, config);
		},
		_ => {
		},
	};
}
