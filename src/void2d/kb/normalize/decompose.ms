import { KbShapeConfig } from "../config";
import { kbBoundsFail } from "../blob";
import { KB_GLYPH_SENTINEL, KbGlyph, kbCodepointToGlyph, kbInsertGlyphAfter } from "../glyph";
import { KbScratch, kbFreeGlyph } from "../scratch";
import {
	KB_GLYPH_FLAG_DO_NOT_DECOMPOSE,
	KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE0,
	KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE1,
} from "../shapeTables";
import { kbDecompositionCodepoint, kbDecompositionSize } from "../unicode";

export function decompose(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const font = config.font;

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (kbDecompositionSize(storage.glyphs[glyph].decomposition) != 0) {
			let prevAnchor = storage.glyphs[glyph].prev;

			const stack: KbGlyph[] = [storage.glyphs[glyph]];

			kbFreeGlyph(s, glyph);

			while (stack.length > 0) {
				const toDecompose = stack.pop() as KbGlyph;
				let decomposition: uint64 = 0;
				let decompositionSize: uint32 = 0;
				let anyUnsupported = false;
				const decomposed: KbGlyph[] = [];

				if ((toDecompose.flags & KB_GLYPH_FLAG_DO_NOT_DECOMPOSE) == 0) {
					decomposition = toDecompose.decomposition;
					decompositionSize = kbDecompositionSize(decomposition);

					if (decompositionSize == 2 || toDecompose.id == 0) {
						for (let index: uint32 = 0; index < decompositionSize; index++) {
							const decompositionGlyph = kbCodepointToGlyph(
								font,
								kbDecompositionCodepoint(decomposition, index) as int32,
								toDecompose.configPlusOne,
								toDecompose.userIdOrCodepointIndex,
							);
							if (decompositionGlyph.id == 0) {
								anyUnsupported = true;
							}
							decomposed.push(decompositionGlyph);
						}
					} else {
						anyUnsupported = true;
					}
				}

				if (anyUnsupported || decompositionSize == 0) {
					prevAnchor = kbInsertGlyphAfter(storage, prevAnchor, toDecompose);
				} else {
					if (decompositionSize > 2) {
						throw kbBoundsFail(
							"decomposition of more than two codepoints",
							decompositionSize as int64,
						);
					}
					if ((decomposition & KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE0) != 0) {
						decomposed[0].flags |= KB_GLYPH_FLAG_DO_NOT_DECOMPOSE;
					}
					if ((decomposition & KB_UNICODE_DECOMPOSITION_DO_NOT_RECURSE1) != 0) {
						decomposed[1].flags |= KB_GLYPH_FLAG_DO_NOT_DECOMPOSE;
					}
					// The C keeps a stack, so the last codepoint goes in first.
					for (let index: uint32 = 0; index < decompositionSize; index++) {
						stack.push(decomposed[(decompositionSize - 1 - index) as int32]);
					}
				}
			}

			glyph = prevAnchor;
		}
		glyph = storage.glyphs[glyph].next;
	}
}
