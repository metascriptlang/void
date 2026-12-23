import { kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GSUB, kbBoundsFail, kbBlobTableData } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistSort, kbDllistSwap } from "../dllist";
import {
	KB_GLYPH_SENTINEL,
	KB_NO_GLYPH,
	KbGlyph,
	KbGlyphStorage,
	kbInsertGlyphBefore,
	kbZeroGlyph,
} from "../glyph";
import { kbInSet32 } from "../inset";
import { KbScratch } from "../scratch";
import { kbSubstitute1, kbWouldSubstitute } from "../shapeConfig";
import {
	KB_GLYPH_FLAG_ABVF,
	KB_GLYPH_FLAG_BLWF,
	KB_GLYPH_FLAG_HALF,
	KB_GLYPH_FLAG_PREF,
	KB_GLYPH_FLAG_PSTF,
	KB_INDIC_SYLLABIC_CLASS_COUNT,
	KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_OTHER,
	KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER,
	KB_INDIC_SYLLABIC_CLASS_RA,
	KB_INDIC_SYLLABIC_CLASS_REPHA,
	KB_INDIC_SYLLABIC_CLASS_VOWEL,
	KB_INDIC_SYLLABIC_CLASS_ZWJ,
	KB_INDIC_SYLLABIC_CLASS_ZWNJ,
	KB_REPH_ENCODING_EXPLICIT,
	KB_REPH_ENCODING_IMPLICIT,
	KB_REPH_ENCODING_LOGICAL_REPHA,
	KB_SCRIPT_KANNADA,
	KB_SKIP_FLAG_ZWJ,
	KB_SKIP_FLAG_ZWNJ,
	KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT,
	KB_SYLLABIC_POSITION_POSTBASE_CONSONANT,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { JOINER_CLASSES, CONSONANT_CLASSES } from "./classes";
import {
	positionReph,
	positionBase,
	moveNuktasBeforeHalants,
	widenPositions,
	narrowPositions,
	attachToTheRight,
	inheritBasePosition,
} from "./syllablePositions";
import { KbSyllable, scanSyllable } from "./syllable";

function reorderKannadaRaViramaZwj(this ref syllable: KbSyllable, storage: KbGlyphStorage): void {
	const g = storage.glyphs;
	if (
		syllable.glyphCount >= 3 &&
		g[syllable.firstGlyphs[0]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_RA &&
		g[syllable.firstGlyphs[1]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT &&
		g[syllable.firstGlyphs[2]].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
	) {
		const virama = syllable.firstGlyphs[1];
		const joiner = syllable.firstGlyphs[2];
		kbDllistSwap(storage, virama, joiner);

		syllable.firstGlyphs[1] = joiner;
		syllable.firstGlyphs[2] = virama;
	}
}

function findReph(
	this ref syllable: KbSyllable,
	s: KbScratch,
	config: KbShapeConfig,
	lookupList: int64,
): void {
	const g = s.storage.glyphs;
	const first = syllable.firstGlyphs[0];
	const second = syllable.firstGlyphs[1];
	const third = syllable.firstGlyphs[2];

	match (config.indicScriptProperties.rephEncoding) {
		KB_REPH_ENCODING_LOGICAL_REPHA => {
			if (g[first].syllabicClass == KB_INDIC_SYLLABIC_CLASS_REPHA) {
				syllable.rephFlags = 0;
				syllable.rephGlyphCount = 1;
			}
		},
		KB_REPH_ENCODING_IMPLICIT => {
			if (
				syllable.glyphCount >= 2 &&
				g[second].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
			) {
				const scratch: KbGlyph[] = [g[first], g[second]];
				if (kbWouldSubstitute(s, lookupList, config.rphf, 0, scratch, 0, 2)) {
					syllable.rephGlyphCount = 2;
				}
			}
		},
		KB_REPH_ENCODING_EXPLICIT => {
			if (
				syllable.glyphCount >= 3 &&
				g[second].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT &&
				g[third].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
			) {
				const scratch: KbGlyph[] = [g[first], g[second], g[third]];
				if (kbWouldSubstitute(s, lookupList, config.rphf, 0, scratch, 0, 3)) {
					syllable.rephGlyphCount = 3;
				}
			}
		},
		_ => {
		},
	};

	if (syllable.rephGlyphCount != 0) {
		let onePastReph = g[syllable.firstGlyphs[syllable.rephGlyphCount - 1]].next;
		while (
			onePastReph != KB_GLYPH_SENTINEL &&
			kbInSet32(g[onePastReph].syllabicClass, JOINER_CLASSES)
		) {
			onePastReph = g[onePastReph].next;
		}
		syllable.onePastReph = onePastReph;
	}
}

function insertDottedCircle(
	this ref syllable: KbSyllable,
	storage: KbGlyphStorage,
	dottedCircle: KbGlyph,
): void {
	const g = storage.glyphs;
	syllable.base = kbInsertGlyphBefore(storage, syllable.onePastReph, dottedCircle);
	g[syllable.base].userIdOrCodepointIndex = g[syllable.onePastReph].userIdOrCodepointIndex;
}

function joinsVirama(
	s: KbScratch,
	lookupList: int64,
	feature: int64,
	viramaConsonantVirama: KbGlyph[],
): boolean {
	return (
		kbWouldSubstitute(s, lookupList, feature, 0, viramaConsonantVirama, 0, 2) ||
		kbWouldSubstitute(s, lookupList, feature, 0, viramaConsonantVirama, 1, 2)
	);
}

function findBase(
	this ref syllable: KbSyllable,
	s: KbScratch,
	config: KbShapeConfig,
	lookupList: int64,
): void {
	const g = s.storage.glyphs;
	const scratch: KbGlyph[] = [config.virama, kbZeroGlyph(), config.virama];

	let sectionFeature = config.pstf;
	let sectionPosition: int32 = KB_SYLLABIC_POSITION_POSTBASE_CONSONANT;
	let syllabicPosition: int32 = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
	let lastClass: int32 = KB_INDIC_SYLLABIC_CLASS_COUNT;

	let glyph = g[syllable.onePastLast].prev;
	while (true) {
		const classValue = g[glyph].syllabicClass as int32;

		if (kbInSet32(classValue, CONSONANT_CLASSES)) {
			scratch[1] = kbSubstitute1(
				s,
				lookupList,
				config.locl,
				KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ,
				g[glyph],
				s.sequentialLookupIndexIndex as int32,
			);

			syllable.base = glyph;

			if (
				joinsVirama(s, lookupList, config.pref, scratch) ||
				joinsVirama(s, lookupList, config.vatu, scratch)
			) {
				syllabicPosition = KB_SYLLABIC_POSITION_POSTBASE_CONSONANT;
			} else {
				let inSection = joinsVirama(s, lookupList, sectionFeature, scratch);
				if (!inSection && sectionPosition == KB_SYLLABIC_POSITION_POSTBASE_CONSONANT) {
					sectionFeature = config.blwf;
					sectionPosition = KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT;
					inSection = joinsVirama(s, lookupList, sectionFeature, scratch);
				}
				if (!inSection) {
					return;
				}
				syllabicPosition = sectionPosition;
			}

			if (syllable.lastConsonant == KB_NO_GLYPH) {
				syllable.lastConsonant = glyph;
				syllable.lastConsonantPosition = syllabicPosition;
			}

			g[glyph].syllabicPosition = syllabicPosition as uint8;
		} else if (
			classValue == KB_INDIC_SYLLABIC_CLASS_VOWEL ||
			classValue == KB_INDIC_SYLLABIC_CLASS_PLACEHOLDER ||
			classValue == KB_INDIC_SYLLABIC_CLASS_DOTTED_CIRCLE
		) {
			syllable.base = glyph;
			return;
		} else if (classValue == KB_INDIC_SYLLABIC_CLASS_HALANT) {
			if (lastClass == KB_INDIC_SYLLABIC_CLASS_ZWJ) {
				return;
			}
			g[glyph].syllabicPosition = syllabicPosition as uint8;
		} else if (
			classValue == KB_INDIC_SYLLABIC_CLASS_NUKTA ||
			classValue == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
			classValue == KB_INDIC_SYLLABIC_CLASS_ZWNJ
		) {
			g[glyph].syllabicPosition = syllabicPosition as uint8;
		}

		lastClass = classValue;
		if (glyph == syllable.onePastReph) {
			return;
		}
		glyph = g[glyph].prev;
	}
}

function flagPreBaseGlyphs(this syllable: KbSyllable, g: KbGlyph[], blwfPostOnly: uint8): void {
	const baseFlags: uint32 = blwfPostOnly == 0 ? KB_GLYPH_FLAG_BLWF : 0;

	let lastClass: int32 = 0;
	let glyph = g[syllable.base].prev;
	while (glyph != syllable.oneBefore) {
		const halfFlag: uint32 =
			lastClass != KB_INDIC_SYLLABIC_CLASS_ZWNJ ? KB_GLYPH_FLAG_HALF : 0;
		g[glyph].flags |= baseFlags | halfFlag;
		lastClass = g[glyph].syllabicClass as int32;
		glyph = g[glyph].prev;
	}
}

function flagPostBaseGlyphs(
	this syllable: KbSyllable,
	s: KbScratch,
	lookupList: int64,
	pref: int64,
): void {
	const g = s.storage.glyphs;
	const scratch: KbGlyph[] = [kbZeroGlyph(), kbZeroGlyph()];
	let lastGlyph = KB_NO_GLYPH;
	let glyph = g[syllable.base].next;
	while (glyph != syllable.onePastLast) {
		scratch[1] = g[glyph];
		if (kbWouldSubstitute(s, lookupList, pref, 0, scratch, 0, 2)) {
			if (lastGlyph == KB_NO_GLYPH) {
				throw kbBoundsFail("pref matched before any post-base glyph", glyph);
			}
			g[lastGlyph].flags |= KB_GLYPH_FLAG_PREF;
			g[glyph].flags |= KB_GLYPH_FLAG_PREF;
		}

		g[glyph].flags |= KB_GLYPH_FLAG_BLWF | KB_GLYPH_FLAG_ABVF | KB_GLYPH_FLAG_PSTF;
		scratch[0] = scratch[1];
		lastGlyph = glyph;
		glyph = g[glyph].next;
	}
}

export function kbIndicBeginCluster(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
	start: int32,
): int32 {
	const storage = s.storage;
	const g = storage.glyphs;

	let onePastNonCluster = start;
	while (
		onePastNonCluster != KB_GLYPH_SENTINEL &&
		(g[onePastNonCluster].syllabicClass == KB_INDIC_SYLLABIC_CLASS_OTHER ||
			g[onePastNonCluster].syllabicClass >= KB_INDIC_SYLLABIC_CLASS_COUNT)
	) {
		onePastNonCluster = g[onePastNonCluster].next;
	}
	if (onePastNonCluster != start) {
		return onePastNonCluster;
	}

	const lookupList = kbGetLookupList(m, m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB));

	let syllable = scanSyllable(s, start);
	if (config.script == KB_SCRIPT_KANNADA) {
		syllable.reorderKannadaRaViramaZwj(storage);
	}

	syllable.findReph(s, config, lookupList);
	if (config.dottedCircle.id != 0 && syllable.broken) {
		syllable.insertDottedCircle(storage, config.dottedCircle);
	} else {
		syllable.findBase(s, config, lookupList);
	}
	syllable.positionReph(g);
	syllable.positionBase(g);

	syllable.moveNuktasBeforeHalants(storage);
	syllable.widenPositions(g);
	syllable.attachToTheRight(g);
	kbDllistSort(storage, g[syllable.oneBefore].next, syllable.onePastLast, true);
	syllable.narrowPositions(g);

	syllable.flagPreBaseGlyphs(g, config.indicScriptProperties.blwfPostOnly);
	syllable.flagPostBaseGlyphs(s, lookupList, config.pref);
	syllable.inheritBasePosition(g);

	s.realCluster = true;
	return syllable.onePastLast;
}
