import { kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GSUB, kbBoundsFail, kbBlobTableData } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistSort, kbDllistSwap } from "../dllist";
import { KB_GLYPH_SENTINEL, KbGlyph, kbInsertGlyphBefore, kbZeroGlyph } from "../glyph";
import { kbInSet32, kbInSet64, kbSet32, kbSet64 } from "../inset";
import { KbScratch } from "../scratch";
import { kbSubstitute1, kbWouldSubstitute } from "../shapeConfig";
import {
	KB_GLYPH_FLAG_ABVF,
	KB_GLYPH_FLAG_BLWF,
	KB_GLYPH_FLAG_HALF,
	KB_GLYPH_FLAG_PREF,
	KB_GLYPH_FLAG_PSTF,
	KB_GLYPH_FLAG_RPHF,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_COUNT,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_OTHER,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_REPHA,
	KB_INDIC_SYLLABIC_CLASS_SYLLABLE_MODIFIER,
	KB_INDIC_SYLLABIC_CLASS_SYMBOL,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_ZWJ,
	KB_INDIC_SYLLABIC_CLASS_ZWNJ,
	KB_INDIC_SYLLABIC_STATE_COUNT,
	KB_INDIC_TRANSITION,
	KB_REPH_ENCODING_EXPLICIT,
	KB_REPH_ENCODING_IMPLICIT,
	KB_REPH_ENCODING_LOGICAL_REPHA,
	KB_SCRIPT_KANNADA,
	KB_SKIP_FLAG_ZWJ,
	KB_SKIP_FLAG_ZWNJ,
	KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT,
	KB_SYLLABIC_POSITION_POSTBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_MATRA,
	KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { NO_GLYPH, JOINER_CLASSES, CONSONANT_CLASSES } from "./classes";

const BROKEN_CLEARING_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_SYMBOL,
]);
const HALANT_OR_VEDIC_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
]);
const BASE_INHERITING_CLASSES: uint64 = kbSet64([
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_VEDIC_SIGN,
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_ZWJ,
	KB_INDIC_SYLLABIC_CLASS_ZWNJ,
]);

function indicTransition(classValue: int64, state: int64): int64 {
	if (classValue >= (KB_INDIC_SYLLABIC_CLASS_COUNT as int64)) {
		throw kbBoundsFail(
			"Indic syllabic class outside the transition table",
			classValue,
		);
	}
	return KB_INDIC_TRANSITION[(classValue *
		(KB_INDIC_SYLLABIC_STATE_COUNT as int64) +
		state) as int32] as int64;
}

export function kbIndicBeginCluster(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
	start: int32,
): int32 {
	const storage = s.storage;
	const g = storage.glyphs;

	let glyph = start;
	let nonCluster = false;
	while (
		glyph != KB_GLYPH_SENTINEL &&
		(g[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_OTHER ||
			g[glyph].syllabicClass >= KB_INDIC_SYLLABIC_CLASS_COUNT)
	) {
		nonCluster = true;
		glyph = g[glyph].next;
	}

	if (nonCluster) {
		return glyph;
	}

	const lookupList = kbGetLookupList(
		m,
		m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB),
	);
	const stateCount = KB_INDIC_SYLLABIC_STATE_COUNT as int64;

	let scanGlyphIndex: int64 = 0;
	let state: int64 = 0;
	let broken: uint64 = 1;
	let brokenState: uint64 = 0;
	const firstGlyphs: int32[] = [NO_GLYPH, NO_GLYPH, NO_GLYPH];

	while (glyph != KB_GLYPH_SENTINEL && state < stateCount) {
		const classValue = g[glyph].syllabicClass as int64;

		if (kbInSet32(classValue, BROKEN_CLEARING_CLASSES)) {
			broken = 0;
		}
		brokenState = (brokenState << 1) | broken;

		if (scanGlyphIndex < 3) {
			firstGlyphs[scanGlyphIndex as int32] = glyph;
		}

		state = indicTransition(classValue, state) - 1;
		if (state < 0) {
			throw kbBoundsFail(
				"Indic transition table produced state zero",
				classValue,
			);
		}
		glyph = g[glyph].next;
		scanGlyphIndex += 1;
	}

	if (state > stateCount) {
		const back = state - stateCount;
		scanGlyphIndex -= back;
		brokenState = brokenState >> ((back & 63) as uint64);

		while (state > stateCount) {
			glyph = g[glyph].prev;
			state -= 1;
		}

		if (scanGlyphIndex < 0) {
			throw kbBoundsFail(
				"Indic syllable backtracked past its first glyph",
				scanGlyphIndex,
			);
		}
		if (scanGlyphIndex == 0) {
			scanGlyphIndex = 1;
		}
	}

	const onePastLastSyllableGlyph = glyph;
	const firstGlyph = firstGlyphs[0];
	const oneBeforeSyllableGlyph = g[firstGlyph].prev;

	if (
		config.script == KB_SCRIPT_KANNADA &&
		scanGlyphIndex >= 3 &&
		g[firstGlyphs[0]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_RA &&
		g[firstGlyphs[1]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT &&
		g[firstGlyphs[2]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
	) {
		kbDllistSwap(storage, firstGlyphs[1], firstGlyphs[2]);

		const swap = firstGlyphs[1];
		firstGlyphs[1] = firstGlyphs[2];
		firstGlyphs[2] = swap;
	}

	let rephFlags: uint32 = KB_GLYPH_FLAG_RPHF;
	let onePastReph = firstGlyphs[0];
	let onePastRephIndex: int32 = 0;
	{
		const rphf = config.rphf;
		const encoding = config.indicScriptProperties.rephEncoding;

		match (encoding) {
			KB_REPH_ENCODING_LOGICAL_REPHA => {
				if (g[firstGlyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_REPHA) {
					rephFlags = 0;
					onePastRephIndex = 1;
				}
			},
			KB_REPH_ENCODING_IMPLICIT => {
				if (
					scanGlyphIndex >= 2 &&
					g[firstGlyphs[1]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
				) {
					const scratch: KbGlyph[] = [g[firstGlyphs[0]], g[firstGlyphs[1]]];
					if (kbWouldSubstitute(s, lookupList, rphf, 0, scratch, 0, 2)) {
						onePastRephIndex = 2;
					}
				}
			},
			KB_REPH_ENCODING_EXPLICIT => {
				if (
					scanGlyphIndex >= 3 &&
					g[firstGlyphs[1]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT &&
					g[firstGlyphs[2]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
				) {
					const scratch: KbGlyph[] = [
						g[firstGlyphs[0]],
						g[firstGlyphs[1]],
						g[firstGlyphs[2]],
					];
					if (kbWouldSubstitute(s, lookupList, rphf, 0, scratch, 0, 3)) {
						onePastRephIndex = 3;
					}
				}
			},
			_ => {
			},
		};

		if (onePastRephIndex != 0) {
			onePastReph = g[firstGlyphs[onePastRephIndex - 1]].next;
			while (
				onePastReph != KB_GLYPH_SENTINEL &&
				kbInSet32(g[onePastReph].syllabicClass, JOINER_CLASSES)
			) {
				onePastReph = g[onePastReph].next;
			}
		}
	}

	const pref = config.pref;
	let baseGlyph = onePastLastSyllableGlyph;
	let lastConsonant = NO_GLYPH;
	let lastConsonantPosition: int32 = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
	if (config.dottedCircle.id != 0 && (brokenState & 1) != 0) {
		baseGlyph = kbInsertGlyphBefore(storage, onePastReph, config.dottedCircle);
		g[baseGlyph].userIdOrCodepointIndex = g[onePastReph].userIdOrCodepointIndex;
	} else {
		const scratch: KbGlyph[] = [config.virama, kbZeroGlyph(), config.virama];

		const locl = config.locl;
		const vatu = config.vatu;

		let sectionFeature = config.pstf;
		let sectionPosition: int32 = KB_SYLLABIC_POSITION_POSTBASE_CONSONANT;
		let syllabicPosition: int32 = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
		let lastClass: int32 = KB_INDIC_SYLLABIC_CLASS_COUNT;

		glyph = g[onePastLastSyllableGlyph].prev;
		let scanning = true;
		while (scanning) {
			const classValue = g[glyph].syllabicClass as int32;
			let stepped = true;

			if (kbInSet32(classValue, CONSONANT_CLASSES)) {
				scratch[1] = kbSubstitute1(
					s,
					lookupList,
					locl,
					KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ,
					g[glyph],
					s.sequentialLookupIndexIndex as int32,
				);

				baseGlyph = glyph;

				if (
					kbWouldSubstitute(s, lookupList, pref, 0, scratch, 0, 2) ||
					kbWouldSubstitute(s, lookupList, pref, 0, scratch, 1, 2) ||
					kbWouldSubstitute(s, lookupList, vatu, 0, scratch, 0, 2) ||
					kbWouldSubstitute(s, lookupList, vatu, 0, scratch, 1, 2)
				) {
					syllabicPosition = KB_SYLLABIC_POSITION_POSTBASE_CONSONANT;
				} else {
					let searching = true;
					while (searching) {
						if (
							kbWouldSubstitute(
								s,
								lookupList,
								sectionFeature,
								0,
								scratch,
								0,
								2,
							) ||
							kbWouldSubstitute(s, lookupList, sectionFeature, 0, scratch, 1, 2)
						) {
							syllabicPosition = sectionPosition;
							searching = false;
						} else if (
							sectionPosition == KB_SYLLABIC_POSITION_POSTBASE_CONSONANT
						) {
							sectionFeature = config.blwf;
							sectionPosition = KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT;
						} else {
							searching = false;
							stepped = false;
							scanning = false;
						}
					}
				}

				if (stepped) {
					if (lastConsonant == NO_GLYPH) {
						lastConsonant = glyph;
						lastConsonantPosition = syllabicPosition;
					}

					g[glyph].syllabicPosition = syllabicPosition as uint8;
				}
			} else if (
				classValue == KB_INDIC_SYLLABIC_CLASS_VOWEL ||
				classValue == KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER ||
				classValue == KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE
			) {
				baseGlyph = glyph;
				stepped = false;
				scanning = false;
			} else if (classValue == KB_INDIC_SYLLABIC_CLASS_HALANT) {
				if (lastClass == KB_INDIC_SYLLABIC_CLASS_ZWJ) {
					stepped = false;
					scanning = false;
				} else {
					g[glyph].syllabicPosition = syllabicPosition as uint8;
				}
			} else if (
				classValue == KB_INDIC_SYLLABIC_CLASS_NUKTA ||
				classValue == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
				classValue == KB_INDIC_SYLLABIC_CLASS_ZWNJ
			) {
				g[glyph].syllabicPosition = syllabicPosition as uint8;
			}

			if (stepped) {
				lastClass = classValue;
				if (glyph == onePastReph) {
					scanning = false;
				} else {
					glyph = g[glyph].prev;
				}
			}
		}
	}

	if (onePastReph != firstGlyph) {
		let rephPosition: int32 = KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH;
		let flags = rephFlags;
		if (baseGlyph == onePastLastSyllableGlyph) {
			rephPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
			flags = 0;

			onePastReph = firstGlyph;
			baseGlyph = firstGlyph;
		}

		for (let rephIndex = 0; rephIndex < onePastRephIndex; rephIndex++) {
			const rephGlyph = firstGlyphs[rephIndex];
			g[rephGlyph].syllabicPosition = rephPosition as uint8;
			g[rephGlyph].flags |= flags;
		}
	}

	if (baseGlyph != onePastLastSyllableGlyph) {
		g[baseGlyph].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

		if (lastConsonant == NO_GLYPH) {
			lastConsonant = baseGlyph;
		}
	}

	{
		let reorderGlyph = g[onePastLastSyllableGlyph].prev;
		while (reorderGlyph != oneBeforeSyllableGlyph) {
			if (g[reorderGlyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_NUKTA) {
				let prev = g[reorderGlyph].prev;

				while (
					prev != oneBeforeSyllableGlyph &&
					kbInSet32(g[prev].syllabicClass, HALANT_OR_VEDIC_CLASSES)
				) {
					const nextPrev = g[prev].prev;

					kbDllistSwap(storage, prev, g[prev].next);

					prev = nextPrev;
				}

				reorderGlyph = prev;
			} else {
				reorderGlyph = g[reorderGlyph].prev;
			}
		}
	}

	{
		let leftMatraCount: int64 = 0;
		glyph = g[oneBeforeSyllableGlyph].next;
		while (glyph != onePastLastSyllableGlyph) {
			let syllabicPosition = (g[glyph].syllabicPosition as int64) << 4;

			if (
				syllabicPosition == (KB_SYLLABIC_POSITION_PREBASE_MATRA as int64) << 4
			) {
				syllabicPosition += (15 - leftMatraCount) & 0xF;
				leftMatraCount += 1;
			}

			g[glyph].syllabicPosition = (syllabicPosition & 0xFF) as uint8;
			glyph = g[glyph].next;
		}
	}

	{
		const rephAttachPosition =
			(KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH as int32) << 4;
		const lastConsonantAttachPosition = (lastConsonantPosition << 4) & 0xFF;
		const prebaseConsonantPosition =
			(KB_SYLLABIC_POSITION_PREBASE_CONSONANT as int32) << 4;

		const currentPosition: int32[] = [
			rephAttachPosition,
			lastConsonantAttachPosition,
		];
		const lastPositionThatWasNotPreBaseMatra: int32[] = [
			rephAttachPosition,
			lastConsonantAttachPosition,
		];
		const lastClass: int32[] = [
			KB_INDIC_SYLLABIC_CLASS_COUNT,
			KB_INDIC_SYLLABIC_CLASS_COUNT,
		];
		const lastConsonantNext =
			lastConsonant != NO_GLYPH
				? g[lastConsonant].next
				: onePastLastSyllableGlyph;
		const at: int32[] = [onePastReph, lastConsonantNext];
		const end: int32[] = [baseGlyph, onePastLastSyllableGlyph];

		while (true) {
			let done = true;

			for (let stateIndex = 0; stateIndex < 2; stateIndex++) {
				if (at[stateIndex] != end[stateIndex]) {
					glyph = at[stateIndex];

					const classValue = g[glyph].syllabicClass as int32;
					if (kbInSet32(classValue, CONSONANT_CLASSES)) {
						g[glyph].syllabicPosition = prebaseConsonantPosition as uint8;
						currentPosition[stateIndex] = prebaseConsonantPosition;
					} else if (
						classValue == KB_INDIC_SYLLABIC_CLASS_MATRA_POST ||
						classValue == KB_INDIC_SYLLABIC_CLASS_MATRA
					) {
						if (
							classValue == KB_INDIC_SYLLABIC_CLASS_MATRA_POST &&
							lastClass[stateIndex] == KB_INDIC_SYLLABIC_CLASS_SYLLABLE_MODIFIER
						) {
							g[g[glyph].prev].syllabicPosition = g[glyph].syllabicPosition;
						}

						currentPosition[stateIndex] = g[glyph].syllabicPosition as int32;
						if (
							currentPosition[stateIndex] >> 4 !=
							KB_SYLLABIC_POSITION_PREBASE_MATRA
						) {
							lastPositionThatWasNotPreBaseMatra[stateIndex] =
								currentPosition[stateIndex];
						}
					} else if (classValue == KB_INDIC_SYLLABIC_CLASS_HALANT) {
						if (
							currentPosition[stateIndex] >> 4 ==
							KB_SYLLABIC_POSITION_PREBASE_MATRA
						) {
							g[glyph].syllabicPosition =
								lastPositionThatWasNotPreBaseMatra[stateIndex] as uint8;
						} else {
							g[glyph].syllabicPosition = currentPosition[stateIndex] as uint8;
						}
					} else if (
						classValue == KB_INDIC_SYLLABIC_CLASS_NUKTA ||
						classValue == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
						classValue == KB_INDIC_SYLLABIC_CLASS_ZWNJ
					) {
						g[glyph].syllabicPosition = currentPosition[stateIndex] as uint8;
					}

					lastClass[stateIndex] = classValue;
					at[stateIndex] = g[glyph].next;
					done = false;
				}
			}

			if (done) {
				break;
			}
		}
	}

	kbDllistSort(
		storage,
		g[oneBeforeSyllableGlyph].next,
		onePastLastSyllableGlyph,
		true,
	);

	glyph = g[oneBeforeSyllableGlyph].next;
	while (glyph != onePastLastSyllableGlyph) {
		g[glyph].syllabicPosition = g[glyph].syllabicPosition >> 4;
		glyph = g[glyph].next;
	}

	{
		const baseFlags: uint32 =
			config.indicScriptProperties.blwfPostOnly == 0 ? KB_GLYPH_FLAG_BLWF : 0;

		let lastClass: int32 = 0;
		glyph = g[baseGlyph].prev;
		while (glyph != oneBeforeSyllableGlyph) {
			const halfFlag: uint32 =
				lastClass != KB_INDIC_SYLLABIC_CLASS_ZWNJ ? KB_GLYPH_FLAG_HALF : 0;
			g[glyph].flags |= baseFlags | halfFlag;
			lastClass = g[glyph].syllabicClass as int32;
			glyph = g[glyph].prev;
		}
	}

	{
		const scratch: KbGlyph[] = [kbZeroGlyph(), kbZeroGlyph()];
		let lastGlyph = NO_GLYPH;
		glyph = g[baseGlyph].next;
		while (glyph != onePastLastSyllableGlyph) {
			scratch[1] = g[glyph];
			if (kbWouldSubstitute(s, lookupList, pref, 0, scratch, 0, 2)) {
				if (lastGlyph == NO_GLYPH) {
					throw kbBoundsFail("pref matched before any post-base glyph", glyph);
				}
				g[lastGlyph].flags |= KB_GLYPH_FLAG_PREF;
				g[glyph].flags |= KB_GLYPH_FLAG_PREF;
			}

			g[glyph].flags |=
				KB_GLYPH_FLAG_BLWF | KB_GLYPH_FLAG_ABVF | KB_GLYPH_FLAG_PSTF;
			scratch[0] = scratch[1];
			lastGlyph = glyph;
			glyph = g[glyph].next;
		}
	}

	if (baseGlyph != onePastLastSyllableGlyph) {
		g[baseGlyph].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

		let next = g[baseGlyph].next;
		while (
			next != onePastLastSyllableGlyph &&
			g[next].syllabicPosition < KB_SYLLABIC_POSITION_SYLLABLE_BASE &&
			kbInSet64(g[next].syllabicClass, BASE_INHERITING_CLASSES)
		) {
			g[next].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

			next = g[next].next;
		}
	}

	s.realCluster = true;
	return onePastLastSyllableGlyph;
}
