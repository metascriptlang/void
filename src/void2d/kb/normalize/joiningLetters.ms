import { kbBoundsFail } from "../blob";
import { KB_GLYPH_SENTINEL, KB_NO_GLYPH, KbGlyph } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_JOINING_FEATURE_FINA,
	KB_JOINING_FEATURE_INIT,
	KB_JOINING_FEATURE_ISOL,
	KB_JOINING_FEATURE_MASK,
	KB_JOINING_FEATURE_MED2,
	KB_JOINING_FEATURE_MEDI,
	KB_JOINING_FEATURE_NONE,
	KB_UNICODE_JOINING_TYPE_DUAL,
	KB_UNICODE_JOINING_TYPE_FORCE,
	KB_UNICODE_JOINING_TYPE_LEFT,
	KB_UNICODE_JOINING_TYPE_NONE,
	KB_UNICODE_JOINING_TYPE_RIGHT,
	KB_UNICODE_JOINING_TYPE_TRANSPARENT,
} from "../shapeTables";

// KBTS__JOINING_FEATURE_TO_GLYPH_FLAG is (1 << (Feature - 1)); feature 0 would shift by a negative
// count in the C.
function setJoiningFeature(glyphs: KbGlyph[], glyph: int32, feature: uint8): void {
	if (feature == KB_JOINING_FEATURE_NONE) {
		throw kbBoundsFail("joining feature 0 has no glyph flag", 0);
	}
	const flag = (1 as uint32) << ((feature as uint32) - 1);
	glyphs[glyph].joiningFeature = feature;
	glyphs[glyph].flags = (glyphs[glyph].flags & ~KB_JOINING_FEATURE_MASK) | flag;
}

function joinsBackward(joiningType: uint8): boolean {
	return match (joiningType) {
		KB_UNICODE_JOINING_TYPE_RIGHT |
			KB_UNICODE_JOINING_TYPE_DUAL |
			KB_UNICODE_JOINING_TYPE_FORCE => true,
		_ => false,
	};
}

function joinsForward(joiningType: uint8): boolean {
	return match (joiningType) {
		KB_UNICODE_JOINING_TYPE_LEFT |
			KB_UNICODE_JOINING_TYPE_DUAL |
			KB_UNICODE_JOINING_TYPE_FORCE => true,
		_ => false,
	};
}

function whenNextJoins(feature: uint8): uint8 {
	return match (feature) {
		KB_JOINING_FEATURE_ISOL => KB_JOINING_FEATURE_INIT,
		KB_JOINING_FEATURE_FINA | KB_JOINING_FEATURE_MEDI => KB_JOINING_FEATURE_MEDI,
		KB_JOINING_FEATURE_MED2 => KB_JOINING_FEATURE_MED2,
		_ => KB_JOINING_FEATURE_NONE,
	};
}

export function kbFlagJoiningLetters(s: KbScratch): void {
	const glyphs = s.storage.glyphs;
	let previous = KB_NO_GLYPH;
	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const joiningType = glyphs[glyph].joiningType;
		if (joiningType != KB_UNICODE_JOINING_TYPE_TRANSPARENT) {
			if (
				previous != KB_NO_GLYPH &&
				joinsForward(glyphs[previous].joiningType) &&
				joinsBackward(joiningType)
			) {
				setJoiningFeature(glyphs, previous, whenNextJoins(glyphs[previous].joiningFeature));
				setJoiningFeature(glyphs, glyph, KB_JOINING_FEATURE_FINA);
			} else if (joiningType != KB_UNICODE_JOINING_TYPE_NONE) {
				setJoiningFeature(glyphs, glyph, KB_JOINING_FEATURE_ISOL);
			}
			previous = glyph;
		}
		glyph = glyphs[glyph].next;
	}
}
