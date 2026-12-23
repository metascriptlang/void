import { graphemeProperty } from "./grapheme";
import { rangeValue, unpackRanges } from "./unicodeRanges";
import { WORD_BREAK_PACKED } from "./wordBreakTable";

enum WordClass {
	Other,
	CR,
	LF,
	Newline,
	Extend,
	ZWJ,
	Format,
	Katakana,
	HebrewLetter,
	ALetter,
	SingleQuote,
	DoubleQuote,
	MidNumLet,
	MidLetter,
	MidNum,
	Numeric,
	ExtendNumLet,
	RegionalIndicator,
	WSegSpace,
}

const WORD_CLASS: int32 = 31;
const LETTER_WITHOUT_CLASS: int32 = 1 << 5;

let wordRangesCache: uint32[] = new Array(0);

function wordPacked(codepoint: int32): int32 {
	if (codepoint < 0 || codepoint > 0x10FFFF) { return 0; }
	if (wordRangesCache.length == 0) { wordRangesCache = unpackRanges(WORD_BREAK_PACKED, 6); }
	return rangeValue(wordRangesCache, 6, 63, codepoint);
}

function isNewline(c: WordClass): boolean {
	return c == WordClass.CR || c == WordClass.LF || c == WordClass.Newline;
}

function isLetter(c: WordClass): boolean {
	return c == WordClass.ALetter || c == WordClass.HebrewLetter;
}

function joinsLetters(c: WordClass): boolean {
	return c == WordClass.MidLetter || c == WordClass.MidNumLet || c == WordClass.SingleQuote;
}

function joinsDigits(c: WordClass): boolean {
	return c == WordClass.MidNum || c == WordClass.MidNumLet || c == WordClass.SingleQuote;
}

function holdsWord(c: WordClass): boolean {
	return isLetter(c) || c == WordClass.Numeric || c == WordClass.Katakana;
}

// WB5 to WB16 between units[j - 1] and units[j]; a unit is a character with the marks WB4 folds
// into it.
function unitsBreak(units: Readonly<Span<WordClass>>, j: int32): boolean {
	const a: WordClass = units[j - 1];
	const b: WordClass = units[j];
	const before: WordClass = j > 1 ? units[j - 2] : WordClass.Other;
	const after: WordClass = j + 1 < (units.length as int32) ? units[j + 1] : WordClass.Other;
	if (isLetter(a) && isLetter(b)) { return false; }
	if (isLetter(a) && joinsLetters(b) && isLetter(after)) { return false; }
	if (isLetter(before) && joinsLetters(a) && isLetter(b)) { return false; }
	if (a == WordClass.HebrewLetter && b == WordClass.SingleQuote) { return false; }
	if (a == WordClass.HebrewLetter && b == WordClass.DoubleQuote && after == WordClass.HebrewLetter) {
		return false;
	}
	if (before == WordClass.HebrewLetter && a == WordClass.DoubleQuote && b == WordClass.HebrewLetter) {
		return false;
	}
	if ((a == WordClass.Numeric || isLetter(a)) && b == WordClass.Numeric) { return false; }
	if (a == WordClass.Numeric && isLetter(b)) { return false; }
	if (before == WordClass.Numeric && joinsDigits(a) && b == WordClass.Numeric) { return false; }
	if (a == WordClass.Numeric && joinsDigits(b) && after == WordClass.Numeric) { return false; }
	if (a == WordClass.Katakana && b == WordClass.Katakana) { return false; }
	if (b == WordClass.ExtendNumLet && (holdsWord(a) || a == WordClass.ExtendNumLet)) { return false; }
	if (a == WordClass.ExtendNumLet && holdsWord(b)) { return false; }
	if (a == WordClass.RegionalIndicator && b == WordClass.RegionalIndicator) {
		let run: int32 = 0;
		let at: int32 = j - 1;
		while (at >= 0 && units[at] == WordClass.RegionalIndicator) {
			run = run + 1;
			at = at - 1;
		}
		return run % 2 == 0;
	}
	return true;
}

// What Intl.Segmenter answers at granularity "word": the codepoints from start up to end, and
// whether they are a word rather than what stands between two.
export struct WordSegment {
	start: int32;
	end: int32;
	wordLike: boolean;
}

// UAX #29 (UCD 18.0.0) with no dictionary, so an ideograph, a Hiragana letter or a Thai letter is
// a segment of its own.
export function wordSegments(codepoints: Readonly<Span<int32>>): Vec<WordSegment> {
	const count: int32 = codepoints.length as int32;
	let classes: Vec<WordClass> = new Array(0);
	let units: Vec<WordClass> = new Array(0);
	let unitOf: Vec<int32> = new Array(0);
	for (let i: int32 = 0; i < count; i++) {
		const c: WordClass = (wordPacked(codepoints[i]) & WORD_CLASS) as WordClass;
		const folds: boolean = (c == WordClass.Extend || c == WordClass.Format || c == WordClass.ZWJ) &&
			i > 0 && !isNewline(classes[i - 1]);
		classes.push(c);
		if (!folds) { units.push(c); }
		unitOf.push((units.length as int32) - 1);
	}
	let segments: Vec<WordSegment> = new Array(0);
	let start: int32 = 0;
	let word: boolean = false;
	let connectors: int32 = 0;
	for (let i: int32 = 0; i <= count; i++) {
		if (i > 0 && (i == count || breaksAt(codepoints, classes, units, unitOf, i))) {
			segments.push({ start: start, end: i, wordLike: word || connectors > 1 });
			start = i;
			word = false;
			connectors = 0;
		}
		if (i == count) { break; }
		word = word || holdsWord(classes[i]) || (wordPacked(codepoints[i]) & LETTER_WITHOUT_CLASS) != 0;
		if (classes[i] == WordClass.ExtendNumLet) { connectors = connectors + 1; }
	}
	return segments;
}

// WB3 to WB4, which read the characters as they stand.
function breaksAt(
	codepoints: Readonly<Span<int32>>, classes: Readonly<Span<WordClass>>,
	units: Readonly<Span<WordClass>>, unitOf: Readonly<Span<int32>>, i: int32,
): boolean {
	const a: WordClass = classes[i - 1];
	const b: WordClass = classes[i];
	if (a == WordClass.CR && b == WordClass.LF) { return false; }
	if (isNewline(a) || isNewline(b)) { return true; }
	if (a == WordClass.ZWJ && graphemeProperty(codepoints[i]).pictographic) { return false; }
	if (a == WordClass.WSegSpace && b == WordClass.WSegSpace) { return false; }
	if (unitOf[i] == unitOf[i - 1]) { return false; }
	return unitsBreak(units, unitOf[i]);
}
