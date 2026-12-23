import { kbBoundsFail, kbU16 } from "../blob";
import { KbFont } from "../font";
import {
	KB_FREE_GLYPH_SENTINEL,
	KbGlyph,
	KbGlyphStorage,
	kbGlyphIsValid,
	kbPopGlyphList,
	kbPushGlyphList,
	kbZeroGlyph,
} from "../glyph";
import {
	KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION,
	KB_SUBSTITUTION_RESULT_FLAG_TRIED_TO_INSERT_WHILE_CHECK_ONLY,
} from "../shapeTables";
import {
	KB_LOOKUP_STACK_SIZE,
	KbScratch,
	kbBeginLookupApplication,
	kbEndLookupApplication,
	kbUnbucketGlyph,
} from "../scratch";
import { kbDoSubstitution } from "../gsub";

export function kbDummyScratch(font: KbFont, storage: KbGlyphStorage): KbScratch {
	const result = new KbScratch(font, storage);
	for (let frameIndex = 0; frameIndex < KB_LOOKUP_STACK_SIZE; frameIndex++) {
		result.frames.push({
			inputGlyph: 0,
			startIndex: 0,
			lookupIndex: 0,
			subtableIndex: 0,
			records: 0,
			recordCount: 0,
			recordIndex: 0,
		});
	}
	return result;
}

function takeGlyphSlot(storage: KbGlyphStorage): int32 {
	let result = storage.glyphs[KB_FREE_GLYPH_SENTINEL].next;
	if (result != KB_FREE_GLYPH_SENTINEL) {
		storage.glyphs[storage.glyphs[result].prev].next =
			storage.glyphs[result].next;
		storage.glyphs[storage.glyphs[result].next].prev =
			storage.glyphs[result].prev;
	} else {
		result = storage.glyphs.length as int32;
		storage.glyphs.push(kbZeroGlyph());
	}
	return result;
}

function releaseGlyphSlot(storage: KbGlyphStorage, slot: int32): void {
	storage.glyphs[slot].next = KB_FREE_GLYPH_SENTINEL;
	storage.glyphs[slot].prev = storage.glyphs[KB_FREE_GLYPH_SENTINEL].prev;
	storage.glyphs[storage.glyphs[slot].prev].next = slot;
	storage.glyphs[KB_FREE_GLYPH_SENTINEL].prev = slot;
}

function startFrame(s: KbScratch, glyph: int32, lookupIndex: int32): void {
	s.frames[0] = {
		inputGlyph: glyph,
		startIndex: 0,
		lookupIndex,
		subtableIndex: 0,
		records: 0,
		recordCount: 0,
		recordIndex: 0,
	};
	s.frameCount = 1;
}

function featureLookupIndices(
	s: KbScratch,
	lookupList: int64,
	feature: int64,
): int32[] {
	const result: int32[] = [];
	if (lookupList != 0 && feature != 0) {
		const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
		const count = m.kbU16(feature + 2);
		for (let lookupIndexIndex = 0; lookupIndexIndex <
		count; lookupIndexIndex++) {
			result.push(m.kbU16(feature + 4 + (lookupIndexIndex as int64) * 2));
		}
	}
	return result;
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
	const lookupIndices = featureLookupIndices(s, lookupList, feature);
	const result = takeGlyphSlot(storage);
	const tempSentinel = takeGlyphSlot(storage);

	storage.glyphs[result] = glyph;
	storage.glyphs[tempSentinel].prev = result;
	storage.glyphs[tempSentinel].next = result;
	storage.glyphs[result].prev = tempSentinel;
	storage.glyphs[result].next = tempSentinel;
	const list = kbPushGlyphList(storage, result, result);

	let done = false;
	for (let lookupIndexIndex = 0; lookupIndexIndex < lookupIndices.length &&
	!done; lookupIndexIndex++) {
		startFrame(s, result, lookupIndices[lookupIndexIndex]);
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
			if (
				(flags &
					KB_SUBSTITUTION_RESULT_FLAG_TRIED_TO_INSERT_WHILE_CHECK_ONLY) !=
				0
			) {
				done = true;
				break;
			}
		}
	}
	s.frameCount = 0;

	kbPopGlyphList(storage, list);
	const out = storage.glyphs[result];
	// The C works on a stack copy; an entry it bucketed afresh points at that stack and nothing reads it
	// again, so the slot must not leave one live. The copied entry of the original is left alone.
	if (storage.glyphs[result].bucketedPlusOne != glyph.bucketedPlusOne) {
		kbUnbucketGlyph(s, result);
	}
	releaseGlyphSlot(storage, result);
	releaseGlyphSlot(storage, tempSentinel);
	return out;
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
	const lookupIndices = featureLookupIndices(s, lookupList, feature);
	let result = false;

	const tempSentinel = takeGlyphSlot(storage);
	const slots: int32[] = [];
	for (let slotIndex = 0; slotIndex < count; slotIndex++) {
		slots.push(takeGlyphSlot(storage));
	}
	for (let slotIndex = 0; slotIndex < count; slotIndex++) {
		const slot = slots[slotIndex];
		storage.glyphs[slot] = glyphs[first + slotIndex];
		storage.glyphs[slot].prev =
			slotIndex == 0 ? tempSentinel : slots[slotIndex - 1];
		storage.glyphs[slot].next =
			slotIndex == count - 1 ? tempSentinel : slots[slotIndex + 1];
	}
	storage.glyphs[tempSentinel].next = slots[0];
	storage.glyphs[tempSentinel].prev = slots[count - 1];

	const list = kbPushGlyphList(storage, slots[0], slots[count - 1]);

	for (let lookupIndexIndex = 0; lookupIndexIndex < lookupIndices.length &&
	!result; lookupIndexIndex++) {
		let current = slots[0];
		while (kbGlyphIsValid(current) && !result) {
			startFrame(s, current, lookupIndices[lookupIndexIndex]);
			kbBeginLookupApplication(s, current);

			while (s.frameCount != 0) {
				const flags = kbDoSubstitution(s, lookupList, 0, 0, true, skipFlags, 0);
				if ((flags & KB_SUBSTITUTION_RESULT_FLAG_MATCHED_SUBSTITUTION) != 0) {
					result = true;
					break;
				}
			}
			if (!result) {
				current = kbEndLookupApplication(s);
			}
		}
	}
	s.frameCount = 0;

	kbPopGlyphList(storage, list);
	for (const slot of slots) {
		releaseGlyphSlot(storage, slot);
	}
	releaseGlyphSlot(storage, tempSentinel);
	return result;
}
