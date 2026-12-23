import { kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GSUB, kbBoundsFail, kbBlobTableData } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistSort, kbDllistSwap } from "../dllist";
import {
	KB_GLYPH_SENTINEL,
	KbGlyph,
	KbGlyphStorage,
	kbInsertGlyphBefore,
	kbZeroGlyph,
} from "../glyph";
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

struct KbSyllable {
	firstGlyphs: int32[3];
	glyphCount: int64;
	broken: boolean;
	oneBefore: int32;
	onePastLast: int32;
	rephFlags: uint32;
	rephGlyphCount: int32;
	onePastReph: int32;
	base: int32;
	lastConsonant: int32;
	lastConsonantPosition: int32;
}

function indicTransition(classValue: int64, state: int64): int64 {
	if (classValue >= (KB_INDIC_SYLLABIC_CLASS_COUNT as int64)) {
		throw kbBoundsFail("Indic syllabic class outside the transition table", classValue);
	}
	const row = classValue * (KB_INDIC_SYLLABIC_STATE_COUNT as int64);
	return KB_INDIC_TRANSITION[(row + state) as int32] as int64;
}

function scanSyllable(s: KbScratch, start: int32): KbSyllable {
	const g = s.storage.glyphs;
	const stateCount = KB_INDIC_SYLLABIC_STATE_COUNT as int64;
	let firstGlyphs: int32[3] = [NO_GLYPH, NO_GLYPH, NO_GLYPH];

	let glyph = start;
	let glyphCount: int64 = 0;
	let state: int64 = 0;
	let broken: uint64 = 1;
	let brokenState: uint64 = 0;

	while (glyph != KB_GLYPH_SENTINEL && state < stateCount) {
		const classValue = g[glyph].syllabicClass as int64;

		if (kbInSet32(classValue, BROKEN_CLEARING_CLASSES)) {
			broken = 0;
		}
		brokenState = (brokenState << 1) | broken;

		if (glyphCount < 3) {
			firstGlyphs[glyphCount as int32] = glyph;
		}

		state = indicTransition(classValue, state) - 1;
		if (state < 0) {
			throw kbBoundsFail("Indic transition table produced state zero", classValue);
		}
		glyph = g[glyph].next;
		glyphCount += 1;
	}

	if (state > stateCount) {
		const back = state - stateCount;
		glyphCount -= back;
		brokenState = brokenState >> ((back & 63) as uint64);

		for (let step: int64 = 0; step < back; step++) {
			glyph = g[glyph].prev;
		}

		if (glyphCount < 0) {
			throw kbBoundsFail("Indic syllable backtracked past its first glyph", glyphCount);
		}
		if (glyphCount == 0) {
			glyphCount = 1;
		}
	}

	return {
		firstGlyphs,
		glyphCount,
		broken: (brokenState & 1) != 0,
		oneBefore: g[firstGlyphs[0]].prev,
		onePastLast: glyph,
		rephFlags: KB_GLYPH_FLAG_RPHF,
		rephGlyphCount: 0,
		onePastReph: firstGlyphs[0],
		base: glyph,
		lastConsonant: NO_GLYPH,
		lastConsonantPosition: KB_SYLLABIC_POSITION_SYLLABLE_BASE,
	};
}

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

			if (syllable.lastConsonant == NO_GLYPH) {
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

function positionReph(this ref syllable: KbSyllable, g: KbGlyph[]): void {
	const firstGlyph = syllable.firstGlyphs[0];
	if (syllable.onePastReph == firstGlyph) {
		return;
	}
	let rephPosition: int32 = KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH;
	let flags = syllable.rephFlags;
	if (syllable.base == syllable.onePastLast) {
		rephPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
		flags = 0;

		syllable.onePastReph = firstGlyph;
		syllable.base = firstGlyph;
	}

	for (let rephIndex = 0; rephIndex < syllable.rephGlyphCount; rephIndex++) {
		const rephGlyph = syllable.firstGlyphs[rephIndex];
		g[rephGlyph].syllabicPosition = rephPosition as uint8;
		g[rephGlyph].flags |= flags;
	}
}

function positionBase(this ref syllable: KbSyllable, g: KbGlyph[]): void {
	if (syllable.base == syllable.onePastLast) {
		return;
	}
	g[syllable.base].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

	if (syllable.lastConsonant == NO_GLYPH) {
		syllable.lastConsonant = syllable.base;
	}
}

function moveNuktasBeforeHalants(this syllable: KbSyllable, storage: KbGlyphStorage): void {
	const g = storage.glyphs;
	let glyph = g[syllable.onePastLast].prev;
	while (glyph != syllable.oneBefore) {
		let prev = g[glyph].prev;
		if (g[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_NUKTA) {
			while (
				prev != syllable.oneBefore &&
				kbInSet32(g[prev].syllabicClass, HALANT_OR_VEDIC_CLASSES)
			) {
				const nextPrev = g[prev].prev;

				kbDllistSwap(storage, prev, g[prev].next);

				prev = nextPrev;
			}
		}
		glyph = prev;
	}
}

// The low nibble orders the left matras backwards until the sort; narrowPositions drops it.
function widenPositions(this syllable: KbSyllable, g: KbGlyph[]): void {
	const leftMatra = (KB_SYLLABIC_POSITION_PREBASE_MATRA as int64) << 4;
	let leftMatraCount: int64 = 0;

	let glyph = g[syllable.oneBefore].next;
	while (glyph != syllable.onePastLast) {
		let syllabicPosition = (g[glyph].syllabicPosition as int64) << 4;

		if (syllabicPosition == leftMatra) {
			syllabicPosition += (15 - leftMatraCount) & 0xF;
			leftMatraCount += 1;
		}

		g[glyph].syllabicPosition = (syllabicPosition & 0xFF) as uint8;
		glyph = g[glyph].next;
	}
}

function narrowPositions(this syllable: KbSyllable, g: KbGlyph[]): void {
	let glyph = g[syllable.oneBefore].next;
	while (glyph != syllable.onePastLast) {
		g[glyph].syllabicPosition = g[glyph].syllabicPosition >> 4;
		glyph = g[glyph].next;
	}
}

struct KbAttachRange {
	at: int32;
	end: int32;
	position: int32;
	lastPositionThatWasNotPreBaseMatra: int32;
	lastClass: int32;
}

function attachRangeFrom(at: int32, end: int32, position: int32): KbAttachRange {
	return {
		at,
		end,
		position,
		lastPositionThatWasNotPreBaseMatra: position,
		lastClass: KB_INDIC_SYLLABIC_CLASS_COUNT,
	};
}

function attachNext(this ref range: KbAttachRange, g: KbGlyph[]): void {
	const glyph = range.at;
	if (glyph == range.end) {
		return;
	}

	const classValue = g[glyph].syllabicClass as int32;
	if (kbInSet32(classValue, CONSONANT_CLASSES)) {
		range.position = (KB_SYLLABIC_POSITION_PREBASE_CONSONANT as int32) << 4;
		g[glyph].syllabicPosition = range.position as uint8;
	} else if (
		classValue == KB_INDIC_SYLLABIC_CLASS_MATRA_POST ||
		classValue == KB_INDIC_SYLLABIC_CLASS_MATRA
	) {
		if (
			classValue == KB_INDIC_SYLLABIC_CLASS_MATRA_POST &&
			range.lastClass == KB_INDIC_SYLLABIC_CLASS_SYLLABLE_MODIFIER
		) {
			g[g[glyph].prev].syllabicPosition = g[glyph].syllabicPosition;
		}

		range.position = g[glyph].syllabicPosition as int32;
		if (range.position >> 4 != KB_SYLLABIC_POSITION_PREBASE_MATRA) {
			range.lastPositionThatWasNotPreBaseMatra = range.position;
		}
	} else if (classValue == KB_INDIC_SYLLABIC_CLASS_HALANT) {
		g[glyph].syllabicPosition = (
			range.position >> 4 == KB_SYLLABIC_POSITION_PREBASE_MATRA
				? range.lastPositionThatWasNotPreBaseMatra
				: range.position
		) as uint8;
	} else if (
		classValue == KB_INDIC_SYLLABIC_CLASS_NUKTA ||
		classValue == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
		classValue == KB_INDIC_SYLLABIC_CLASS_ZWNJ
	) {
		g[glyph].syllabicPosition = range.position as uint8;
	}

	range.lastClass = classValue;
	range.at = g[glyph].next;
}

function attachToTheRight(this syllable: KbSyllable, g: KbGlyph[]): void {
	const afterLastConsonant =
		syllable.lastConsonant != NO_GLYPH
			? g[syllable.lastConsonant].next
			: syllable.onePastLast;
	let preBase = attachRangeFrom(
		syllable.onePastReph,
		syllable.base,
		(KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH as int32) << 4,
	);
	let postConsonant = attachRangeFrom(
		afterLastConsonant,
		syllable.onePastLast,
		(syllable.lastConsonantPosition << 4) & 0xFF,
	);

	while (preBase.at != preBase.end || postConsonant.at != postConsonant.end) {
		preBase.attachNext(g);
		postConsonant.attachNext(g);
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
	let lastGlyph = NO_GLYPH;
	let glyph = g[syllable.base].next;
	while (glyph != syllable.onePastLast) {
		scratch[1] = g[glyph];
		if (kbWouldSubstitute(s, lookupList, pref, 0, scratch, 0, 2)) {
			if (lastGlyph == NO_GLYPH) {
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

function inheritBasePosition(this syllable: KbSyllable, g: KbGlyph[]): void {
	if (syllable.base == syllable.onePastLast) {
		return;
	}
	g[syllable.base].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;

	let next = g[syllable.base].next;
	while (
		next != syllable.onePastLast &&
		g[next].syllabicPosition < KB_SYLLABIC_POSITION_SYLLABLE_BASE &&
		kbInSet64(g[next].syllabicClass, BASE_INHERITING_CLASSES)
	) {
		g[next].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
		next = g[next].next;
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
