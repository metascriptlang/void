import { KbUnpackedLookup } from "./access";
import { kbBoundsFail, kbU16 } from "./blob";
import { KbScratch } from "./scratch";
import { KbSequenceLookupResult, KbSequenceQuery } from "./match/sequenceRules";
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

function sequenceLookup(
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	query: KbSequenceQuery,
): KbSequenceLookupResult {
	const key = (query.lookup.type << 16) | m.kbU16(query.base);
	return match (key) {
		0x50001 | 0x70001 => sequenceContext1(s, m, query),
		0x50002 | 0x70002 => sequenceContext2(s, m, query),
		0x50003 | 0x70003 => sequenceContext3(s, m, query),
		0x60001 | 0x80001 => chainedSequenceContext1(s, m, query),
		0x60002 | 0x80002 => chainedSequenceContext2(s, m, query),
		0x60003 | 0x80003 => chainedSequenceContext3(s, m, query),
		_ => unhandledSequenceLookup(key, query.base),
	};
}

export function kbDoSequenceLookup(
	s: KbScratch,
	lookup: KbUnpackedLookup,
	base: int64,
	coverIndex: int64,
	atGlyph: int32,
	skipFlags: uint32,
): KbSequenceLookupResult {
	return sequenceLookup(s, s.font.blob, { lookup, base, coverIndex, atGlyph, skipFlags });
}
