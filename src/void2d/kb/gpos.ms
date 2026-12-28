import {
	KbUnpackedLookup,
	kbCoverGlyph,
	kbGetLookup,
	kbLookupBeginsWithCoverage,
	kbUnpackLookup,
} from "./access";
import {
	KB_BLOB_TABLE_ID_GDEF,
	kbBlobTableData,
	kbBoundsFail,
	kbU16,
	kbU32,
} from "./blob";
import { KB_GLYPH_SENTINEL } from "./glyph";
import {
	kbDoSequenceLookup,
	kbGlyphPassesLookupFilter,
	kbSkipFlagsGposRegular,
	kbSkipFlagsGposSequence,
	kbSkipGlyph,
} from "./match";
import {
	KbScratch,
	kbGlyphIncludedInLookupSubtable,
	kbSetLookupOnePastLastGlyph,
} from "./scratch";
import { cursiveAdjustment } from "./gpos/cursive";
import { markToBaseAdjustment, markToLigatureAdjustment } from "./gpos/markAttachment";
import { KbGposStep } from "./gpos/step";
import { pairAdjustment, singleAdjustment } from "./gpos/valueAdjustment";

struct KbNestedGlyph {
	glyph: int32;
	index: int64;
}

function nestedGlyphAt(
	step: Readonly<KbGposStep>,
	s: KbScratch,
	sequenceSkipFlags: uint32,
	recordSequenceIndex: int32,
): KbNestedGlyph {
	let index: int64 = 0;
	let sequenceIndex: int32 = 0;
	let glyph = step.glyph;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (!kbSkipGlyph(s, glyph, step.lookup, sequenceSkipFlags)) {
			if (sequenceIndex == recordSequenceIndex) {
				return { glyph, index };
			}
			sequenceIndex += 1;
		}
		index += 1;
		glyph = s.storage.glyphs[glyph].next;
	}
	return { glyph: step.glyph, index };
}

function applyRecord(
	step: Readonly<KbGposStep>,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	sequenceSkipFlags: uint32,
	record: int64,
): void {
	const lookupListIndex = m.kbU16(record + 2);
	const packedLookup = kbGetLookup(m, step.lookupList, lookupListIndex);
	const lookup = kbUnpackLookup(m, m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF), packedLookup);
	const nested = nestedGlyphAt(step, s, sequenceSkipFlags, m.kbU16(record));

	for (let subtableIndex: int64 = 0; subtableIndex < lookup.subtableCount; subtableIndex++) {
		const applied = kbDoSingleAdjustment(
			s,
			step.lookupList,
			lookupListIndex as int64,
			subtableIndex,
			lookup,
			packedLookup + m.kbU16(lookup.subtableOffsets + subtableIndex * 2),
			nested.glyph,
			step.startIndex + nested.index,
			step.requestedSkipFlags,
		);
		if (applied) {
			break;
		}
	}
}

function contextualAdjustment(
	this ref step: KbGposStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const sequenceSkipFlags = kbSkipFlagsGposSequence(step.requestedSkipFlags);
	const found = kbDoSequenceLookup(
		s,
		step.lookup,
		step.base,
		step.coverIndex,
		step.glyph,
		sequenceSkipFlags,
	);
	if (!found.matched) {
		return false;
	}

	for (let recordIndex: int64 = 0; recordIndex < found.recordCount; recordIndex++) {
		applyRecord(step, s, m, sequenceSkipFlags, found.records + recordIndex * 4);
	}

	step.onePastLastGlyphIndex =
		step.startIndex + (found.inputSequenceCountIncludingSkippedGlyphs as int64);
	step.onePastLastGlyph = found.onePastLastGlyphMatched;
	return true;
}

function unhandledAdjustmentType(type: int32, base: int64): boolean {
	throw kbBoundsFail(`unhandled positioning lookup type ${type}`, base);
}

function adjust(this ref step: KbGposStep, s: KbScratch, m: Readonly<Span<uint8>>): boolean {
	while (step.lookup.type == 9) {
		step.lookup.type = m.kbU16(step.base + 2);
		step.base += m.kbU32(step.base + 4);
	}

	if (!kbGlyphPassesLookupFilter(s, step.glyph, step.lookup)) {
		return false;
	}
	if (kbLookupBeginsWithCoverage(true, step.lookup.type, m.kbU16(step.base))) {
		const coverage = step.base + m.kbU16(step.base + 2);
		const cover = kbCoverGlyph(m, coverage, s.storage.glyphs[step.glyph].id as int32);
		if (!cover.valid) {
			return false;
		}
		step.coverIndex = cover.index;
	}

	const result = match (step.lookup.type) {
		1 => step.singleAdjustment(s, m),
		2 => step.pairAdjustment(s, m),
		3 => step.cursiveAdjustment(s, m),
		4 | 6 => step.markToBaseAdjustment(s, m),
		5 => step.markToLigatureAdjustment(s, m),
		7 | 8 => step.contextualAdjustment(s, m),
		_ => unhandledAdjustmentType(step.lookup.type, step.base),
	};
	kbSetLookupOnePastLastGlyph(s, step.onePastLastGlyphIndex, step.onePastLastGlyph);
	return result;
}

export function kbDoSingleAdjustment(
	s: KbScratch,
	lookupList: int64,
	lookupIndex: int64,
	subtableIndex: int64,
	lookup: KbUnpackedLookup,
	base: int64,
	currentGlyph: int32,
	startIndex: int64,
	requestedSkipFlags: uint32,
): boolean {
	if (!kbGlyphIncludedInLookupSubtable(s, true, lookupIndex, subtableIndex, currentGlyph)) {
		return false;
	}
	let step: KbGposStep = {
		lookup,
		base,
		coverIndex: 0,
		glyph: currentGlyph,
		lookupList,
		startIndex,
		requestedSkipFlags,
		regularSkipFlags: kbSkipFlagsGposRegular(requestedSkipFlags),
		onePastLastGlyphIndex: startIndex + 1,
		onePastLastGlyph: s.storage.glyphs[currentGlyph].next,
	};
	return step.adjust(s, s.font.blob);
}
