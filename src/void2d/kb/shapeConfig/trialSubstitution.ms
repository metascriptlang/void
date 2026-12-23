import { kbBoundsFail, kbU16 } from "../blob";
import {
	KbGlyph,
	KbGlyphStorage,
	kbGlyphIsValid,
	kbPopGlyphList,
	kbPushGlyphList,
	kbReleaseGlyphSlot,
	kbTakeGlyphSlot,
} from "../glyph";
import { kbDoSubstitution } from "../gsub";
import {
	KbScratch,
	kbBeginLookupApplication,
	kbEndLookupApplication,
	kbLookupFrame,
	kbUnbucketGlyph,
} from "../scratch";
import {
	KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION,
	KB_SUBSTITUTION_RESULT_FLAG_TRIED_TO_INSERT_WHILE_CHECK_ONLY,
} from "../shapeTables";

function startFrame(s: KbScratch, glyph: int32, lookupIndex: int32): void {
	s.frames[0] = kbLookupFrame(glyph, lookupIndex);
	s.frameCount = 1;
}

function featureLookupIndices(s: KbScratch, lookupList: int64, feature: int64): int32[] {
	const result: int32[] = [];
	if (lookupList != 0 && feature != 0) {
		const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
		const count = m.kbU16(feature + 2);
		for (let index = 0; index < count; index++) {
			result.push(m.kbU16(feature + 4 + (index as int64) * 2));
		}
	}
	return result;
}

function linkRing(storage: KbGlyphStorage, sentinel: int32, slots: int32[]): void {
	const glyphs = storage.glyphs;
	let previous = sentinel;
	for (const slot of slots) {
		glyphs[previous].next = slot;
		glyphs[slot].prev = previous;
		previous = slot;
	}
	glyphs[previous].next = sentinel;
	glyphs[sentinel].prev = previous;
}

function substituteUntilInsert(
	s: KbScratch,
	lookupList: int64,
	skipFlags: uint32,
	sequentialLookupIndex: int32,
): boolean {
	while (s.frameCount != 0) {
		const flags = kbDoSubstitution(
			s,
			lookupList,
			sequentialLookupIndex,
			0,
			false,
			skipFlags,
			0,
		);
		if ((flags & KB_SUBSTITUTION_RESULT_FLAG_TRIED_TO_INSERT_WHILE_CHECK_ONLY) != 0) {
			return false;
		}
	}
	return true;
}

export function kbSubstitute1(
	s: KbScratch,
	lookupList: int64,
	feature: int64,
	skipFlags: uint32,
	glyph: KbGlyph,
	sequentialLookupIndex: int32,
): KbGlyph {
	const storage = s.storage;
	const result = kbTakeGlyphSlot(storage);
	const tempSentinel = kbTakeGlyphSlot(storage);
	storage.glyphs[result] = glyph;
	linkRing(storage, tempSentinel, [result]);
	const list = kbPushGlyphList(storage, result, result);

	for (const lookupIndex of featureLookupIndices(s, lookupList, feature)) {
		startFrame(s, result, lookupIndex);
		if (!substituteUntilInsert(s, lookupList, skipFlags, sequentialLookupIndex)) {
			break;
		}
	}
	s.frameCount = 0;

	kbPopGlyphList(storage, list);
	const out = storage.glyphs[result];
	// The C works on a stack copy; an entry it bucketed afresh points at that stack and nothing
	// reads it again, so the slot must not leave one live. The copied entry of the original is left
	// alone.
	if (storage.glyphs[result].bucketedPlusOne != glyph.bucketedPlusOne) {
		kbUnbucketGlyph(s, result);
	}
	kbReleaseGlyphSlot(storage, result);
	kbReleaseGlyphSlot(storage, tempSentinel);
	return out;
}

function lookupMatches(
	s: KbScratch,
	lookupList: int64,
	lookupIndex: int32,
	skipFlags: uint32,
	first: int32,
): boolean {
	let current = first;
	while (kbGlyphIsValid(current)) {
		startFrame(s, current, lookupIndex);
		kbBeginLookupApplication(s, current);
		while (s.frameCount != 0) {
			const flags = kbDoSubstitution(s, lookupList, 0, 0, true, skipFlags, 0);
			if ((flags & KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION) != 0) {
				return true;
			}
		}
		current = kbEndLookupApplication(s);
	}
	return false;
}

export function kbWouldSubstitute(
	s: KbScratch,
	lookupList: int64,
	feature: int64,
	skipFlags: uint32,
	glyphs: KbGlyph[],
	first: int32,
	count: int32,
): boolean {
	if (count < 1 || count > 4) {
		throw kbBoundsFail("WouldSubstitute glyph count outside 1..4", count);
	}
	const storage = s.storage;
	const tempSentinel = kbTakeGlyphSlot(storage);
	const slots: int32[] = [];
	for (let index = 0; index < count; index++) {
		const slot = kbTakeGlyphSlot(storage);
		storage.glyphs[slot] = glyphs[first + index];
		slots.push(slot);
	}
	linkRing(storage, tempSentinel, slots);
	const list = kbPushGlyphList(storage, slots[0], slots[count - 1]);

	let result = false;
	for (const lookupIndex of featureLookupIndices(s, lookupList, feature)) {
		if (lookupMatches(s, lookupList, lookupIndex, skipFlags, slots[0])) {
			result = true;
			break;
		}
	}
	s.frameCount = 0;

	kbPopGlyphList(storage, list);
	for (const slot of slots) {
		kbReleaseGlyphSlot(storage, slot);
	}
	kbReleaseGlyphSlot(storage, tempSentinel);
	return result;
}
