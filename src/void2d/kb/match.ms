import { KbUnpackedLookup } from "./access";
import { kbBoundsFail, kbU16 } from "./blob";
import { KbScratch } from "./scratch";
import { KbSequenceLookupResult } from "./match/sequenceRules";
import { sequenceContext1, sequenceContext2, sequenceContext3 } from "./match/sequenceContext";
import {
	chainedSequenceContext1,
	chainedSequenceContext2,
	chainedSequenceContext3,
} from "./match/chainedContext";
export { KbSequenceLookupResult } from "./match/sequenceRules";
export {
	KB_LOOKUP_FLAG_RIGHT_TO_LEFT,
	kbSkipFlagsGsubRegular,
	kbSkipFlagsGsubSequence,
	kbSkipFlagsGposRegular,
	kbSkipFlagsGposSequence,
	KbSequenceMatch,
	kbGlyphPassesLookupFilter,
	kbSkipGlyph,
	kbNextGlyph,
	kbMatchCoverageSequence,
} from "./match/skip";

function unhandledSequenceLookup(
	key: int32,
	base: int64,
): KbSequenceLookupResult {
	throw kbBoundsFail(`unhandled sequence lookup type and format ${key}`, base);
}

export function kbDoSequenceLookup(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	base: int64,
	coverIndex: int64,
	atGlyph: int32,
	skipFlags: uint32,
): KbSequenceLookupResult {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	const key = (lookup.type << 16) | m.kbU16(base);
	return match (key) {
		0x50001 | 0x70001 => sequenceContext1(
			s,
			lookup,
			base,
			coverIndex,
			atGlyph,
			skipFlags,
		),
		0x50002 | 0x70002 => sequenceContext2(
			s,
			lookup,
			base,
			atGlyph,
			skipFlags,
		),
		0x50003 | 0x70003 => sequenceContext3(
			s,
			lookup,
			base,
			atGlyph,
			skipFlags,
		),
		0x60001 | 0x80001 => chainedSequenceContext1(
			s,
			lookup,
			base,
			coverIndex,
			atGlyph,
			skipFlags,
		),
		0x60002 | 0x80002 => chainedSequenceContext2(
			s,
			lookup,
			base,
			atGlyph,
			skipFlags,
		),
		0x60003 | 0x80003 => chainedSequenceContext3(
			s,
			lookup,
			base,
			atGlyph,
			skipFlags,
		),
		_ => unhandledSequenceLookup(key, base),
	};
}
