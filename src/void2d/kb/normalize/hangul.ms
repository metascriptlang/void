import { KbShapeConfig } from "../config";
import { KbFont } from "../font";
import {
	KB_FREE_GLYPH_SENTINEL,
	KB_GLYPH_SENTINEL,
	KbGlyph,
	KbGlyphStorage,
	kbCodepointToGlyph,
	kbInsertGlyphBefore,
} from "../glyph";
import { kbHasNoWidth } from "../ops/metrics";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_LJMO,
	KB_GLYPH_FLAG_TJMO,
	KB_GLYPH_FLAG_VJMO,
	KB_HANGUL_SYLLABLE_TYPE_L,
	KB_HANGUL_SYLLABLE_TYPE_LV,
	KB_HANGUL_SYLLABLE_TYPE_LVT,
	KB_HANGUL_SYLLABLE_TYPE_NONE,
	KB_HANGUL_SYLLABLE_TYPE_T,
	KB_HANGUL_SYLLABLE_TYPE_V,
} from "../shapeTables";

const FIRST_SYLLABLE: uint32 = 0xAC00;
const LAST_SYLLABLE: uint32 = 0xD7A3;

struct KbHangulInfo {
	codepoint: uint32;
	syllableType: uint32;
	composable: boolean;
}

function inRange(codepoint: uint32, first: uint32, last: uint32): boolean {
	return codepoint >= first && codepoint <= last;
}

function hangulSyllableInfo(codepoint: uint32): KbHangulInfo {
	let syllableType = KB_HANGUL_SYLLABLE_TYPE_NONE;
	let composable = false;
	if (inRange(codepoint, 0x1100, 0x115F)) {
		syllableType = KB_HANGUL_SYLLABLE_TYPE_L;
		composable = codepoint < 0x1113;
	} else if (inRange(codepoint, 0x1160, 0x11A7)) {
		syllableType = KB_HANGUL_SYLLABLE_TYPE_V;
		composable = inRange(codepoint, 0x1161, 0x1175);
	} else if (inRange(codepoint, 0x11A8, 0x11FF)) {
		syllableType = KB_HANGUL_SYLLABLE_TYPE_T;
		composable = codepoint < 0x11C3;
	} else if (inRange(codepoint, 0xA960, 0xA97C)) {
		syllableType = KB_HANGUL_SYLLABLE_TYPE_L;
	} else if (inRange(codepoint, FIRST_SYLLABLE, LAST_SYLLABLE)) {
		syllableType = (codepoint - FIRST_SYLLABLE) % 28 == 0
			? KB_HANGUL_SYLLABLE_TYPE_LV
			: KB_HANGUL_SYLLABLE_TYPE_LVT;
		composable = true;
	} else if (inRange(codepoint, 0xD7B0, 0xD7C6)) {
		syllableType = KB_HANGUL_SYLLABLE_TYPE_V;
	} else if (inRange(codepoint, 0xD7CB, 0xD7FB)) {
		syllableType = KB_HANGUL_SYLLABLE_TYPE_T;
	}
	return { codepoint, syllableType, composable };
}

struct KbSyllableJamo {
	precomposed: uint32;
	l: int64;
	v: int64;
	t: int64;
	toneMark: uint32;
	composable: boolean;
	next: int32;
}

function takeJamo(
	this ref jamo: KbSyllableJamo,
	glyphs: KbGlyph[],
	syllableType: uint32,
): KbHangulInfo | null {
	if (jamo.next == KB_GLYPH_SENTINEL) {
		return null;
	}
	const info = hangulSyllableInfo(glyphs[jamo.next].codepoint);
	if (info.syllableType != syllableType) {
		return null;
	}
	jamo.next = glyphs[jamo.next].next;
	return info;
}

function takeToneMark(this ref jamo: KbSyllableJamo, glyphs: KbGlyph[]): void {
	if (
		jamo.next != KB_GLYPH_SENTINEL &&
		inRange(glyphs[jamo.next].codepoint, 0x302E, 0x302F)
	) {
		jamo.toneMark = glyphs[jamo.next].codepoint;
		jamo.next = glyphs[jamo.next].next;
	}
}

function readSyllable(glyphs: KbGlyph[], glyph: int32): KbSyllableJamo {
	let jamo: KbSyllableJamo = {
		precomposed: 0,
		l: 0,
		v: 0,
		t: 0,
		toneMark: 0,
		composable: false,
		next: glyphs[glyph].next,
	};

	const lInfo = hangulSyllableInfo(glyphs[glyph].codepoint);
	if (lInfo.syllableType >= KB_HANGUL_SYLLABLE_TYPE_LV) {
		const sIndex = (lInfo.codepoint - FIRST_SYLLABLE) as int64;
		const tIndex = sIndex % 28;
		jamo.precomposed = lInfo.codepoint;
		jamo.composable = true;
		jamo.l = 0x1100 + sIndex / 588;
		jamo.v = 0x1161 + (sIndex % 588) / 28;
		jamo.t = tIndex != 0 ? 0x11A7 + tIndex : 0;
	} else if (lInfo.syllableType == KB_HANGUL_SYLLABLE_TYPE_L) {
		jamo.l = lInfo.codepoint as int64;
		const vInfo = jamo.takeJamo(glyphs, KB_HANGUL_SYLLABLE_TYPE_V);
		if (vInfo != null) {
			jamo.v = vInfo.codepoint as int64;
			jamo.composable = lInfo.composable && vInfo.composable;
		}
	}
	if (jamo.v == 0) {
		return jamo;
	}

	if (jamo.t == 0) {
		const tInfo = jamo.takeJamo(glyphs, KB_HANGUL_SYLLABLE_TYPE_T);
		if (tInfo != null) {
			jamo.t = tInfo.codepoint as int64;
			jamo.composable &&= tInfo.composable;
		}
	}
	jamo.takeToneMark(glyphs);
	return jamo;
}

function syllableGlyphs(
	jamo: Readonly<KbSyllableJamo>,
	font: KbFont,
	configPlusOne: int32,
	userId: int32,
): KbGlyph[] {
	if (jamo.composable) {
		const lv = (FIRST_SYLLABLE as int64) + (jamo.l - 0x1100) * 588 + (jamo.v - 0x1161) * 28;
		const codepoint = jamo.t == 0 ? lv : lv + (jamo.t - 0x11A7);
		const whole = kbCodepointToGlyph(font, codepoint as int32, configPlusOne, userId);
		if (whole.id != 0) {
			return [whole];
		}
	}

	let l = kbCodepointToGlyph(font, jamo.l as int32, configPlusOne, userId);
	l.flags |= KB_GLYPH_FLAG_LJMO;
	let v = kbCodepointToGlyph(font, jamo.v as int32, configPlusOne, userId);
	v.flags |= KB_GLYPH_FLAG_VJMO;
	const parts = [l, v];
	if (jamo.t != 0) {
		let t = kbCodepointToGlyph(font, jamo.t as int32, configPlusOne, userId);
		t.flags |= KB_GLYPH_FLAG_TJMO;
		parts.push(t);
	}
	if (jamo.precomposed == 0 || !parts.some(part => part.id == 0)) {
		return parts;
	}
	const kept = [kbCodepointToGlyph(font, jamo.precomposed as int32, configPlusOne, userId)];
	const info = hangulSyllableInfo(jamo.precomposed);
	if (jamo.t != 0 && info.syllableType == KB_HANGUL_SYLLABLE_TYPE_LV) {
		kept.push(parts[2]);
	}
	return kept;
}

function composeSyllable(
	jamo: Readonly<KbSyllableJamo>,
	font: KbFont,
	configPlusOne: int32,
	userId: int32,
): KbGlyph[] {
	if (jamo.v == 0) {
		return [];
	}
	const syllable = syllableGlyphs(jamo, font, configPlusOne, userId);
	if (jamo.toneMark == 0) {
		return syllable;
	}
	const tone = kbCodepointToGlyph(font, jamo.toneMark as int32, configPlusOne, userId);
	const overstrikes = kbHasNoWidth(font.blob[0 .. font.blob.length], tone.id as int64);
	return overstrikes ? [...syllable, tone] : [tone, ...syllable];
}

function replaceGlyphs(
	storage: KbGlyphStorage,
	first: int32,
	next: int32,
	replacements: KbGlyph[],
): void {
	const glyphs = storage.glyphs;
	const lastConsumed = glyphs[next].prev;
	const before = glyphs[first].prev;

	// Remove the sub-list from the main list.
	glyphs[before].next = glyphs[lastConsumed].next;
	glyphs[glyphs[lastConsumed].next].prev = before;

	// Send it to the front of the free list.
	glyphs[first].prev = KB_FREE_GLYPH_SENTINEL;
	glyphs[lastConsumed].next = glyphs[KB_FREE_GLYPH_SENTINEL].next;
	glyphs[glyphs[first].prev].next = first;
	glyphs[glyphs[lastConsumed].next].prev = lastConsumed;

	for (const replacement of replacements) {
		kbInsertGlyphBefore(storage, next, replacement);
	}
}

export function kbNormalizeHangul(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const font = config.font;

	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		const userId = glyphs[glyph].userIdOrCodepointIndex;
		const configPlusOne = glyphs[glyph].configPlusOne;
		const jamo = readSyllable(glyphs, glyph);

		const replacements = composeSyllable(jamo, font, configPlusOne, userId);
		if (replacements.length == 0) {
			const codepoint = glyphs[glyph].codepoint as int32;
			replacements.push(kbCodepointToGlyph(font, codepoint, configPlusOne, userId));
		}
		replaceGlyphs(storage, glyph, jamo.next, replacements);
		glyph = jamo.next;
	}
}
