import { KB_DELETED_SORT_KEY, KbGlyphConfig } from "../glyph";
import { KbBucketed, KbScratch } from "./state";

export const KB_BUCKETED_GLYPHS_PER_BLOCK: int32 = 64;

export function kbUnbucketGlyph(s: KbScratch, glyph: int32): void {
	const bucketedPlusOne = s.storage.glyphs[glyph].bucketedPlusOne;
	if (bucketedPlusOne != 0) {
		s.blockEntries[bucketedPlusOne - 1].sortKey = KB_DELETED_SORT_KEY;
		s.storage.glyphs[glyph].bucketedPlusOne = 0;
	}
}

export function kbBucketedGlyphIsValid(entry: KbBucketed): boolean {
	return entry.sortKey != KB_DELETED_SORT_KEY;
}

// The C keeps bucket entries in 64-entry blocks recycled last-freed-first, and a glyph's Bucketed
// pointer outlives its bucket, so ShapeDirect can write a deletion into an entry another bucket now
// owns. Blocks are kept so that write lands where the C's lands.
function newBucketedGlyphBlock(s: KbScratch): int32 {
	if (s.freeBlocks.length > 0) {
		const block = s.freeBlocks.pop() as int32;
		s.blockCounts[block] = 0;
		return block;
	}
	const block = s.blockCounts.length as int32;
	s.blockCounts.push(0);
	for (let entryIndex = 0; entryIndex <
	KB_BUCKETED_GLYPHS_PER_BLOCK; entryIndex++) {
		s.blockEntries.push({ glyph: 0, sortKey: 0, featureValue: 0 });
	}
	return block;
}

export function kbBucketLength(s: KbScratch, bucketIndex: int32): int32 {
	const blocks = s.bucketBlocks[bucketIndex];
	if (blocks.length == 0) {
		return 0;
	}
	return (
		((blocks.length as int32) - 1) * KB_BUCKETED_GLYPHS_PER_BLOCK +
		s.blockCounts[blocks[blocks.length - 1]]
	);
}

function bucketEntryIndex(
	s: KbScratch,
	bucketIndex: int32,
	position: int32,
): int32 {
	return (
		s.bucketBlocks[bucketIndex][position / KB_BUCKETED_GLYPHS_PER_BLOCK] *
			KB_BUCKETED_GLYPHS_PER_BLOCK +
		(position % KB_BUCKETED_GLYPHS_PER_BLOCK)
	);
}

export function kbBucketEntry(
	s: KbScratch,
	bucketIndex: int32,
	position: int32,
): KbBucketed {
	return s.blockEntries[bucketEntryIndex(s, bucketIndex, position)];
}

function insertGlyphIntoBucket(
	s: KbScratch,
	bucketIndex: int32,
	glyph: int32,
	featureValue: uint16,
): void {
	const blocks = s.bucketBlocks[bucketIndex];
	if (
		blocks.length == 0 ||
		s.blockCounts[blocks[blocks.length - 1]] == KB_BUCKETED_GLYPHS_PER_BLOCK
	) {
		blocks.push(newBucketedGlyphBlock(s));
	}
	const block = blocks[blocks.length - 1];
	const entry = block * KB_BUCKETED_GLYPHS_PER_BLOCK + s.blockCounts[block];
	s.blockCounts[block] = s.blockCounts[block] + 1;
	s.blockEntries[entry] = {
		glyph,
		sortKey: s.storage.glyphs[glyph].sortKey,
		featureValue,
	};
	s.storage.glyphs[glyph].bucketedPlusOne = entry + 1;
	s.storage.glyphs[glyph].bucketedBucketIndex = bucketIndex as uint16;
}

function lsbPositionOrBitWidth32(value: uint32): int32 {
	if (value == 0) {
		return 32;
	}
	let at: int32 = 0;
	while (((value >> (at as uint32)) & 1) == 0) {
		at++;
	}
	return at;
}

function maskBelowBit(bit: int32): uint32 {
	return (((1 as int64) << (bit as int64)) - 1) as uint32;
}

function lookupWordBits(
	s: KbScratch,
	config: KbGlyphConfig | null,
	matrixWord: int64,
	rowWord: int64,
): uint32 {
	if (config === null) {
		return s.idSequentialLookupMatrix[matrixWord];
	}
	return (
		(s.idSequentialLookupMatrix[matrixWord] |
			config.enabledLookupBits[rowWord]) &
		~config.disabledLookupBits[rowWord]
	);
}

function nonBinaryFeatureValue(
	config: KbGlyphConfig,
	sequentialLookupIndex: int32,
): uint16 {
	for (const enabledLookup of config.nonBinaryEnabledLookups) {
		if (enabledLookup.sequentialLookupIndex == sequentialLookupIndex) {
			return enabledLookup.value as uint16;
		}
	}
	return 1;
}

function nextSequentialLookup(
	s: KbScratch,
	config: KbGlyphConfig | null,
	id: int64,
	minimumSequentialLookupIndex: int64,
): int32 | null {
	const lookupCount = s.sequentialLookupCount as int64;
	const row = id * ((lookupCount + 31) & ~(31 as int64));
	const onePastLastWord = (row + lookupCount - 1) / 32 + 1;
	const wordsBeforeRow = row / 32;

	const first = row + minimumSequentialLookupIndex;
	let word = first / 32;
	let bits: uint32 =
		lookupWordBits(s, config, word, word - wordsBeforeRow) &
		~maskBelowBit((first % 32) as int32);
	while (bits == 0) {
		word += 1;
		if (word >= onePastLastWord) {
			return null;
		}
		bits = lookupWordBits(s, config, word, word - wordsBeforeRow);
	}
	return ((word * 32 - row) as int32) + lsbPositionOrBitWidth32(bits);
}

export function kbBucketGlyph(
	s: KbScratch,
	glyph: int32,
	minimumSequentialLookupIndex: int32,
): boolean {
	if (minimumSequentialLookupIndex >= s.sequentialLookupCount) {
		return false;
	}
	const id = s.storage.glyphs[glyph].id as int64;
	if (id >= (s.configGlyphCount as int64)) {
		insertGlyphIntoBucket(s, minimumSequentialLookupIndex, glyph, 1);
		return false;
	}

	const configPlusOne = s.storage.glyphs[glyph].configPlusOne;
	const config = configPlusOne != 0 ? s.storage.configs[configPlusOne - 1] : null;
	const lookupIndex = nextSequentialLookup(
		s,
		config,
		id,
		minimumSequentialLookupIndex as int64,
	);
	if (lookupIndex == null) {
		return false;
	}
	const featureValue: uint16 = config !== null ? nonBinaryFeatureValue(config, lookupIndex) : 1;
	insertGlyphIntoBucket(s, lookupIndex, glyph, featureValue);
	return true;
}

export function kbSortGlyphBucket(
	s: KbScratch,
	sequentialLookupIndex: int32,
): void {
	const total = kbBucketLength(s, sequentialLookupIndex);
	if (total == 0) {
		return;
	}

	let deletedCount: int32 =
		kbBucketEntry(s, sequentialLookupIndex, 0).sortKey == KB_DELETED_SORT_KEY
			? 1
			: 0;

	for (let forwardIndex = 1; forwardIndex < total; forwardIndex++) {
		const bucketed = kbBucketEntry(s, sequentialLookupIndex, forwardIndex);
		const sortKey = bucketed.sortKey;

		let backwardIndex = forwardIndex;
		while (backwardIndex > 0) {
			const nextBackwardIndex = backwardIndex - 1;
			const from = bucketEntryIndex(
				s,
				sequentialLookupIndex,
				nextBackwardIndex,
			);
			if (s.blockEntries[from].sortKey > sortKey) {
				const to = bucketEntryIndex(s, sequentialLookupIndex, backwardIndex);
				s.blockEntries[to] = s.blockEntries[from];
				if (s.blockEntries[from].sortKey != KB_DELETED_SORT_KEY) {
					s.storage.glyphs[s.blockEntries[to].glyph].bucketedPlusOne = to + 1;
				}
			} else {
				break;
			}
			backwardIndex = nextBackwardIndex;
		}

		const to = bucketEntryIndex(s, sequentialLookupIndex, backwardIndex);
		s.blockEntries[to] = bucketed;
		if (sortKey != KB_DELETED_SORT_KEY) {
			s.storage.glyphs[bucketed.glyph].bucketedPlusOne = to + 1;
		}

		if (sortKey == KB_DELETED_SORT_KEY) {
			deletedCount++;
		}
	}

	const blocks = s.bucketBlocks[sequentialLookupIndex];
	while (blocks.length > 0) {
		const block = blocks[blocks.length - 1];
		const count = s.blockCounts[block];
		if (deletedCount >= count) {
			deletedCount -= count;
			blocks.pop();
			s.freeBlocks.push(block);
		} else {
			s.blockCounts[block] = count - deletedCount;
			break;
		}
	}
}

export function kbFreeGlyphBucket(
	s: KbScratch,
	sequentialLookupIndex: int32,
): void {
	for (const block of s.bucketBlocks[sequentialLookupIndex]) {
		s.freeBlocks.push(block);
	}
	s.bucketBlocks[sequentialLookupIndex] = [];
}
