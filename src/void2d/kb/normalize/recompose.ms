import { KbShapeConfig } from "../config";
import { kbBoundsFail } from "../blob";
import { kbCodepointToGlyphId } from "../font";
import {
	KB_GLYPH_SENTINEL,
	KB_NO_GLYPH,
	KbGlyph,
	kbCodepointToGlyph,
	kbSetGlyphPreserveLinksAndUserId,
} from "../glyph";
import { KbScratch, kbFreeGlyph, kbNextGlyphUid } from "../scratch";
import {
	KB_DIRECTION_RTL,
	KB_GLYPH_FLAG_DNOM,
	KB_GLYPH_FLAG_FRAC,
	KB_GLYPH_FLAG_NUMR,
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_MAXIMUM_RECOMPOSITION_PARENTS,
	KB_SHAPER_ARABIC,
	KB_SHAPER_HEBREW,
	KB_SHAPER_USE,
	KB_UNICODE_FLAG_DECIMAL_DIGIT,
	KB_UNICODE_FLAG_MIRRORED,
} from "../shapeTables";
import {
	kbDecomposition,
	kbDecompositionCodepoint,
	kbMirrorCodepoint,
	kbParentInfoCount,
	kbParentInfoOffset,
} from "../unicode";
import { KB_PARENT_DELTAS } from "../unicodeTables";

struct KbParent {
	codepoint: uint32;
	codepoint1: uint32;
}

function kbLoadParents(glyph: KbGlyph): KbParent[] {
	const offset = kbParentInfoOffset(glyph.parentInfo);
	const count = kbParentInfoCount(glyph.parentInfo);

	const result: KbParent[] = [];
	for (let parentIndex: uint32 = 0; parentIndex < count; parentIndex++) {
		const delta = KB_PARENT_DELTAS[(offset + parentIndex) as int32];
		const codepoint = ((glyph.codepoint as int64 + (delta as int64)) &
			0xFFFFFFFF) as uint32;
		const decomposition = kbDecomposition(codepoint);
		result.push({
			codepoint,
			codepoint1: kbDecompositionCodepoint(decomposition, 1),
		});
	}
	return result;
}

export function recompose(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const font = config.font;

	let lastBase: int32 = KB_NO_GLYPH;
	let lastBaseParents: KbParent[] = [];
	let parentsPending = false;
	let preSlashDecimalDigitCount: int64 = 0;
	let preSlashGlyph: int32 = KB_NO_GLYPH;
	let digitGlyph: int32 = KB_NO_GLYPH;
	let decimalDigitCount: int64 = 0;
	let inFraction = false;

	const numeratorFlags: uint32 = KB_GLYPH_FLAG_NUMR | KB_GLYPH_FLAG_FRAC;
	const denominatorFlags: uint32 = KB_GLYPH_FLAG_DNOM | KB_GLYPH_FLAG_FRAC;
	const rightToLeftFraction =
		config.shaper == KB_SHAPER_ARABIC || config.shaper == KB_SHAPER_HEBREW;
	const beforeFractionSlashGlyphFlags = rightToLeftFraction
		? denominatorFlags
		: numeratorFlags;
	const afterFractionSlashGlyphFlags = rightToLeftFraction
		? numeratorFlags
		: denominatorFlags;

	const shouldFlip = s.runDirection == KB_DIRECTION_RTL;

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		storage.glyphs[glyph].uid = kbNextGlyphUid(s);

		if (
			shouldFlip &&
			(storage.glyphs[glyph].unicodeFlags & KB_UNICODE_FLAG_MIRRORED) != 0
		) {
			const matchingBracketCodepoint = kbMirrorCodepoint(
				storage.glyphs[glyph].codepoint,
			);
			const matchingBracket = kbCodepointToGlyph(
				font,
				matchingBracketCodepoint as int32,
				storage.glyphs[glyph].configPlusOne,
				0,
			);
			if (matchingBracket.id != 0) {
				kbSetGlyphPreserveLinksAndUserId(storage, glyph, matchingBracket);
			}
		}

		if (storage.glyphs[glyph].combiningClass != 0 && parentsPending) {
			lastBaseParents = kbLoadParents(storage.glyphs[lastBase]);
			parentsPending = false;
			if (
				(lastBaseParents.length as uint32) > KB_MAXIMUM_RECOMPOSITION_PARENTS
			) {
				throw kbBoundsFail(
					"more recomposition parents than the C buffer holds",
					lastBaseParents.length as int64,
				);
			}
		}

		let doubleRecompositionCount = lastBaseParents.length as int64;

		if (storage.glyphs[glyph].combiningClass == 0) {
			lastBase = glyph;
			lastBaseParents = [];
			parentsPending =
				config.shaper != KB_SHAPER_USE ||
				storage.glyphs[glyph].syllabicClass != KB_INDIC_SYLLABIC_CLASS_MATRA;

			doubleRecompositionCount = 0;
		}

		let recomposed = false;

		for (let parentIndex: int64 = 0; parentIndex <
		doubleRecompositionCount; parentIndex++) {
			const parent = lastBaseParents[parentIndex as int32];

			if (storage.glyphs[glyph].codepoint == parent.codepoint1) {
				const parentId = kbCodepointToGlyphId(
					font,
					parent.codepoint as int32,
				) as uint16;

				if (parentId != 0) {
					let parentGlyph = kbCodepointToGlyph(
						font,
						parent.codepoint as int32,
						0,
						0,
					);
					parentGlyph.uid = storage.glyphs[lastBase].uid;
					parentGlyph.userIdOrCodepointIndex =
						storage.glyphs[lastBase].userIdOrCodepointIndex;
					parentGlyph.configPlusOne = storage.glyphs[lastBase].configPlusOne;

					const next = storage.glyphs[glyph].next;
					kbFreeGlyph(s, glyph);
					glyph = next;

					recomposed = true;
					kbSetGlyphPreserveLinksAndUserId(storage, lastBase, parentGlyph);

					lastBaseParents = kbLoadParents(storage.glyphs[lastBase]);

					break;
				} else {
					// This glyph is never good. Forget it.
					const lastIndex = lastBaseParents.length - 1;
					lastBaseParents[parentIndex as int32] = lastBaseParents[lastIndex];
					lastBaseParents.pop();

					doubleRecompositionCount -= 1;
					parentIndex -= 1;
				}
			}
		}

		if (
			(storage.glyphs[glyph].unicodeFlags & KB_UNICODE_FLAG_DECIMAL_DIGIT) != 0
		) {
			if (inFraction) {
				storage.glyphs[glyph].flags |= afterFractionSlashGlyphFlags;
				for (let digitIndex: int64 = 0; digitIndex <
				preSlashDecimalDigitCount; digitIndex++) {
					storage.glyphs[preSlashGlyph].flags |= beforeFractionSlashGlyphFlags;
					preSlashGlyph = storage.glyphs[preSlashGlyph].next;
				}
				preSlashDecimalDigitCount = 0;
			}
			if (decimalDigitCount == 0) {
				digitGlyph = glyph;
			}
			decimalDigitCount += 1;
		} else if (
			storage.glyphs[glyph].codepoint == 0x2044 &&
			(!inFraction || decimalDigitCount != 0)
		) {
			storage.glyphs[glyph].flags |= KB_GLYPH_FLAG_FRAC;
			preSlashDecimalDigitCount = decimalDigitCount;
			preSlashGlyph = digitGlyph;
			inFraction = decimalDigitCount != 0;
			decimalDigitCount = 0;
		} else {
			inFraction = false;
		}

		if (recomposed) {
			glyph = storage.glyphs[glyph].prev;
		}
		glyph = storage.glyphs[glyph].next;
	}
}
