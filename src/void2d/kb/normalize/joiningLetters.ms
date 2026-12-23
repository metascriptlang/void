import { kbBoundsFail } from "../blob";
import { KB_GLYPH_SENTINEL, KB_NO_GLYPH } from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_JOINING_FEATURE_FINA,
	KB_JOINING_FEATURE_INIT,
	KB_JOINING_FEATURE_ISOL,
	KB_JOINING_FEATURE_MED2,
	KB_JOINING_FEATURE_MEDI,
	KB_JOINING_FEATURE_MASK,
	KB_UNICODE_JOINING_TYPE_DUAL,
	KB_UNICODE_JOINING_TYPE_FORCE,
	KB_UNICODE_JOINING_TYPE_LEFT,
	KB_UNICODE_JOINING_TYPE_RIGHT,
	KB_UNICODE_JOINING_TYPE_TRANSPARENT,
} from "../shapeTables";

export function kbFlagJoiningLetters(s: KbScratch): void {
	const storage = s.storage;

	const joinedAfter: uint64 =
		((1 as uint64) << (KB_UNICODE_JOINING_TYPE_RIGHT as uint64)) |
		((1 as uint64) << (KB_UNICODE_JOINING_TYPE_DUAL as uint64)) |
		((1 as uint64) << (KB_UNICODE_JOINING_TYPE_FORCE as uint64));
	const joiningTypesMatchLookup: uint64 =
		(joinedAfter << (8 * (KB_UNICODE_JOINING_TYPE_LEFT as uint64))) |
		(joinedAfter << (8 * (KB_UNICODE_JOINING_TYPE_DUAL as uint64))) |
		(joinedAfter << (8 * (KB_UNICODE_JOINING_TYPE_FORCE as uint64)));

	const joiningFeatureTransition: uint64 =
		((KB_JOINING_FEATURE_INIT as uint64) <<
			(8 * (KB_JOINING_FEATURE_ISOL as uint64))) |
		((KB_JOINING_FEATURE_MEDI as uint64) <<
			(8 * (KB_JOINING_FEATURE_FINA as uint64))) |
		((KB_JOINING_FEATURE_MEDI as uint64) <<
			(8 * (KB_JOINING_FEATURE_MEDI as uint64))) |
		((KB_JOINING_FEATURE_MED2 as uint64) <<
			(8 * (KB_JOINING_FEATURE_MED2 as uint64)));

	// The C starts from a zeroed glyph that is not in the list: it never matches and takes no writes.
	let previous: int32 = KB_NO_GLYPH;

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (
			storage.glyphs[glyph].joiningType != KB_UNICODE_JOINING_TYPE_TRANSPARENT
		) {
			const previousJoiningType =
				previous == KB_NO_GLYPH
					? 0
					: storage.glyphs[previous].joiningType as int32;

			storage.glyphs[glyph].joiningFeature = (
				previousJoiningType == 0
					? KB_JOINING_FEATURE_INIT
					: KB_JOINING_FEATURE_FINA
			) as uint8;

			const matchBit =
				(storage.glyphs[glyph].joiningType as uint64) +
				8 * (previousJoiningType as uint64);
			if (((joiningTypesMatchLookup >> matchBit) & 1) != 0) {
				const previousFeature =
					(joiningFeatureTransition >>
						(8 * (storage.glyphs[previous].joiningFeature as uint64))) &
					0xFF;
				storage.glyphs[previous].joiningFeature = previousFeature as uint8;
				storage.glyphs[previous].flags =
					(storage.glyphs[previous].flags & ~KB_JOINING_FEATURE_MASK) |
					joiningFeatureToGlyphFlag(previousFeature as int32);

				storage.glyphs[glyph].joiningFeature = KB_JOINING_FEATURE_FINA as uint8;
			} else {
				storage.glyphs[glyph].joiningFeature = KB_JOINING_FEATURE_ISOL as uint8;
			}

			if (storage.glyphs[glyph].joiningFeature != 0) {
				storage.glyphs[glyph].flags =
					(storage.glyphs[glyph].flags & ~KB_JOINING_FEATURE_MASK) |
					joiningFeatureToGlyphFlag(
						storage.glyphs[glyph].joiningFeature as int32,
					);
			}

			previous = glyph;
		}
		glyph = storage.glyphs[glyph].next;
	}
}

// KBTS__JOINING_FEATURE_TO_GLYPH_FLAG is (1 << (Feature - 1)); the transition table never yields feature
// 0, which would be a negative shift in the C.
function joiningFeatureToGlyphFlag(feature: int32): uint32 {
	if (feature < 1) {
		throw kbBoundsFail("joining feature 0 has no glyph flag", feature as int64);
	}
	return (1 as uint32) << ((feature - 1) as uint32);
}
