import { BIDI_CLASS_RANGES, BIDI_BRACKETS, BIDI_MIRRORS } from "../bidiTable";
import { rangeValue, pairValue } from "../unicodeRanges";

export enum BidiClass {
	L,
	R,
	AL,
	EN,
	ES,
	ET,
	AN,
	CS,
	NSM,
	BN,
	B,
	S,
	WS,
	ON,
	LRE,
	LRO,
	RLE,
	RLO,
	PDF,
	LRI,
	RLI,
	FSI,
	PDI,
}

export function bidiClassOf(codepoint: int32): BidiClass {
	if (codepoint < 0 || codepoint > 0x10FFFF) { return BidiClass.L; }
	return rangeValue(BIDI_CLASS_RANGES, 5, 31, codepoint) as BidiClass;
}

export function bracketCode(codepoint: int32): int32 {
	return pairValue(BIDI_BRACKETS, codepoint);
}

export function mirrorOf(codepoint: int32): int32 {
	return pairValue(BIDI_MIRRORS, codepoint);
}

export function removedByX9(c: BidiClass): boolean {
	return c == BidiClass.BN || c == BidiClass.LRE || c == BidiClass.RLE ||
		c == BidiClass.LRO || c == BidiClass.RLO || c == BidiClass.PDF;
}

export function isolateInitiator(c: BidiClass): boolean {
	return c == BidiClass.LRI || c == BidiClass.RLI || c == BidiClass.FSI;
}

export function directionOfLevel(level: int32): BidiClass {
	return (level & 1) == 1 ? BidiClass.R : BidiClass.L;
}
