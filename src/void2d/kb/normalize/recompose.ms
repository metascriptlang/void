import { KbShapeConfig } from "../config";
import { kbBoundsFail } from "../blob";
import { KbFont, kbCodepointToGlyphId } from "../font";
import {
	KB_GLYPH_SENTINEL,
	KB_NO_GLYPH,
	KbGlyph,
	KbGlyphStorage,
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
	KB_INDIC_SYLLABIC_CLASS_VOWEL_ABOVE,
	KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE,
	KB_MAXIMUM_RECOMPOSITION_PARENTS,
	KB_SHAPER_ARABIC,
	KB_SHAPER_HEBREW,
	KB_SHAPER_INDIC,
	KB_SHAPER_KHMER,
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

const FRACTION_SLASH: uint32 = 0x2044;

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

struct KbLastBase {
	glyph: int32;
	parents: KbParent[];
	parentsPending: boolean;
}

function loadPendingParents(this ref base: KbLastBase, glyphs: KbGlyph[]): void {
	if (!base.parentsPending) {
		return;
	}
	base.parents = kbLoadParents(glyphs[base.glyph]);
	base.parentsPending = false;
	if ((base.parents.length as uint32) > KB_MAXIMUM_RECOMPOSITION_PARENTS) {
		throw kbBoundsFail(
			"more recomposition parents than the C buffer holds",
			base.parents.length as int64,
		);
	}
}

function absorbMark(
	this ref base: KbLastBase,
	s: KbScratch,
	font: KbFont,
	mark: int32,
): boolean {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const codepoint = glyphs[mark].codepoint;

	let parentIndex = 0;
	while (parentIndex < base.parents.length) {
		const parent = base.parents[parentIndex];
		if (codepoint != parent.codepoint1) {
			parentIndex += 1;
		} else if ((kbCodepointToGlyphId(font, parent.codepoint as int32) as uint16) == 0) {
			// This glyph is never good. Forget it.
			base.parents[parentIndex] = base.parents[base.parents.length - 1];
			base.parents.pop();
		} else {
			let parentGlyph = kbCodepointToGlyph(font, parent.codepoint as int32, 0, 0);
			parentGlyph.uid = glyphs[base.glyph].uid;
			parentGlyph.userIdOrCodepointIndex = glyphs[base.glyph].userIdOrCodepointIndex;
			parentGlyph.configPlusOne = glyphs[base.glyph].configPlusOne;

			kbFreeGlyph(s, mark);
			kbSetGlyphPreserveLinksAndUserId(storage, base.glyph, parentGlyph);
			base.parents = kbLoadParents(glyphs[base.glyph]);
			return true;
		}
	}
	return false;
}

struct KbFractionRun {
	preSlashDigitCount: int64;
	preSlashGlyph: int32;
	digitGlyph: int32;
	digitCount: int64;
	inFraction: boolean;
	beforeSlashFlags: uint32;
	afterSlashFlags: uint32;
}

function emptyFractionRun(shaper: uint32): KbFractionRun {
	const numerator: uint32 = KB_GLYPH_FLAG_NUMR | KB_GLYPH_FLAG_FRAC;
	const denominator: uint32 = KB_GLYPH_FLAG_DNOM | KB_GLYPH_FLAG_FRAC;
	const rightToLeft = shaper == KB_SHAPER_ARABIC || shaper == KB_SHAPER_HEBREW;
	return {
		preSlashDigitCount: 0,
		preSlashGlyph: KB_NO_GLYPH,
		digitGlyph: KB_NO_GLYPH,
		digitCount: 0,
		inFraction: false,
		beforeSlashFlags: rightToLeft ? denominator : numerator,
		afterSlashFlags: rightToLeft ? numerator : denominator,
	};
}

function visitDigit(this ref run: KbFractionRun, glyphs: KbGlyph[], glyph: int32): void {
	if (run.inFraction) {
		glyphs[glyph].flags |= run.afterSlashFlags;
		for (let index: int64 = 0; index < run.preSlashDigitCount; index++) {
			glyphs[run.preSlashGlyph].flags |= run.beforeSlashFlags;
			run.preSlashGlyph = glyphs[run.preSlashGlyph].next;
		}
		run.preSlashDigitCount = 0;
	}
	if (run.digitCount == 0) {
		run.digitGlyph = glyph;
	}
	run.digitCount += 1;
}

function visitGlyph(this ref run: KbFractionRun, glyphs: KbGlyph[], glyph: int32): void {
	if ((glyphs[glyph].unicodeFlags & KB_UNICODE_FLAG_DECIMAL_DIGIT) != 0) {
		run.visitDigit(glyphs, glyph);
	} else if (
		glyphs[glyph].codepoint == FRACTION_SLASH && (!run.inFraction || run.digitCount != 0)
	) {
		glyphs[glyph].flags |= KB_GLYPH_FLAG_FRAC;
		run.preSlashDigitCount = run.digitCount;
		run.preSlashGlyph = run.digitGlyph;
		run.inFraction = run.digitCount != 0;
		run.digitCount = 0;
	} else {
		run.inFraction = false;
	}
}

function mirrorGlyph(storage: KbGlyphStorage, font: KbFont, glyph: int32): void {
	const mirrored = kbCodepointToGlyph(
		font,
		kbMirrorCodepoint(storage.glyphs[glyph].codepoint) as int32,
		storage.glyphs[glyph].configPlusOne,
		0,
	);
	if (mirrored.id != 0) {
		kbSetGlyphPreserveLinksAndUserId(storage, glyph, mirrored);
	}
}

function headsSplitMatra(glyph: Readonly<KbGlyph>): boolean {
	return (
		glyph.syllabicClass == KB_INDIC_SYLLABIC_CLASS_MATRA ||
		glyph.syllabicClass == KB_INDIC_SYLLABIC_CLASS_VOWEL_PRE
	);
}

function isVowelSign(glyph: Readonly<KbGlyph>): boolean {
	return (
		glyph.syllabicClass == KB_INDIC_SYLLABIC_CLASS_MATRA ||
		glyph.syllabicClass == KB_INDIC_SYLLABIC_CLASS_VOWEL_ABOVE
	);
}

export function recompose(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const font = config.font;
	const shouldFlip = s.runDirection == KB_DIRECTION_RTL;
	let base: KbLastBase = { glyph: KB_NO_GLYPH, parents: [], parentsPending: false };
	let fraction = emptyFractionRun(config.shaper);
	const keepsSplitMatras = config.shaper == KB_SHAPER_USE ||
		config.shaper == KB_SHAPER_INDIC || config.shaper == KB_SHAPER_KHMER;

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		glyphs[glyph].uid = kbNextGlyphUid(s);
		if (shouldFlip && (glyphs[glyph].unicodeFlags & KB_UNICODE_FLAG_MIRRORED) != 0) {
			mirrorGlyph(storage, font, glyph);
		}

		const next = glyphs[glyph].next;
		let recomposed = false;
		const heads = glyphs[glyph].combiningClass == 0;
		if (!heads || (glyphs[glyph].prev == base.glyph && isVowelSign(glyphs[glyph]))) {
			base.loadPendingParents(glyphs);
			recomposed = base.absorbMark(s, font, glyph);
		}
		if (heads && !recomposed) {
			base = {
				glyph,
				parents: [],
				parentsPending: !keepsSplitMatras || !headsSplitMatra(glyphs[glyph]),
			};
		}

		fraction.visitGlyph(glyphs, recomposed ? next : glyph);
		glyph = next;
	}
}
