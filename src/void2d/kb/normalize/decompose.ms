import { KbShapeConfig } from "../config";
import { kbBoundsFail } from "../blob";
import { KbFont } from "../font";
import { KB_GLYPH_SENTINEL, KbGlyph, kbCodepointToGlyph, kbInsertGlyphAfter } from "../glyph";
import { KbScratch, kbFreeGlyph } from "../scratch";
import {
	KB_GLYPH_FLAG_DO_NOT_DECOMPOSE,
	KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE0,
	KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE1,
} from "../shapeTables";
import { kbDecompositionCodepoint, kbDecompositionSize } from "../unicode";

function decomposedOnce(font: KbFont, glyph: KbGlyph): KbGlyph[] {
	const parts: KbGlyph[] = [];
	const decomposition = glyph.decomposition;
	const size = kbDecompositionSize(decomposition);
	if ((glyph.flags & KB_GLYPH_FLAG_DO_NOT_DECOMPOSE) != 0 || (size != 2 && glyph.id != 0)) {
		return parts;
	}

	for (let index: uint32 = 0; index < size; index++) {
		const part = kbCodepointToGlyph(
			font,
			kbDecompositionCodepoint(decomposition, index) as int32,
			glyph.configPlusOne,
			glyph.userIdOrCodepointIndex,
		);
		if (part.id == 0) {
			return [];
		}
		parts.push(part);
	}
	if (parts.length == 0) {
		return parts;
	}

	if (size > 2) {
		throw kbBoundsFail("decomposition of more than two codepoints", size as int64);
	}
	if ((decomposition & KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE0) != 0) {
		parts[0].flags |= KB_GLYPH_FLAG_DO_NOT_DECOMPOSE;
	}
	if ((decomposition & KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE1) != 0) {
		parts[1].flags |= KB_GLYPH_FLAG_DO_NOT_DECOMPOSE;
	}
	return parts;
}

export function decompose(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const glyphs = storage.glyphs;

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (kbDecompositionSize(glyphs[glyph].decomposition) != 0) {
			let prevAnchor = glyphs[glyph].prev;
			const stack: KbGlyph[] = [glyphs[glyph]];
			kbFreeGlyph(s, glyph);

			while (stack.length > 0) {
				const toDecompose = stack.pop() as KbGlyph;
				const parts = decomposedOnce(config.font, toDecompose);
				if (parts.length == 0) {
					prevAnchor = kbInsertGlyphAfter(storage, prevAnchor, toDecompose);
				}
				// The C keeps a stack, so the last codepoint goes in first.
				for (let index = parts.length - 1; index >= 0; index--) {
					stack.push(parts[index]);
				}
			}

			glyph = prevAnchor;
		}
		glyph = glyphs[glyph].next;
	}
}
