import {
	KB_BLOB_HEADER_GLYPH_COUNT,
	KB_BLOB_HEADER_GLYPH_LOOKUP_SUBTABLE_MATRIX_OFFSET,
	KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET,
	KB_BLOB_HEADER_LOOKUP_SUBTABLE_COUNT,
	KB_BLOB_HEADER_LOOKUP_SUBTABLE_INDEX_OFFSETS_OFFSET,
	KB_BLOB_TABLE_ID_GDEF,
	kbBlobTableData,
	kbGlyphLookupMatrixIndex,
	kbU16,
	kbU32,
} from "./blob";
import { KbShapeConfig } from "./config";
import { KbFont } from "./font";
import { KB_FREE_GLYPH_SENTINEL, KbGlyphStorage, kbGlyphClasses } from "./glyph";
import { KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION } from "./shapeTables";
import { KB_LOOKUP_STACK_SIZE, KbScratch } from "./scratch/state";
import { kbUnbucketGlyph, kbBucketGlyph } from "./scratch/buckets";
export { KB_LOOKUP_STACK_SIZE, KbBucketed, KbGsubFrame, KbScratch } from "./scratch/state";
export {
	KB_BUCKETED_GLYPHS_PER_BLOCK,
	kbUnbucketGlyph,
	kbBucketedGlyphIsValid,
	kbBucketLength,
	kbBucketEntry,
	kbBucketGlyph,
	kbSortGlyphBucket,
	kbFreeGlyphBucket,
} from "./scratch/buckets";

export function kbPlaceScratch(
	font: KbFont,
	storage: KbGlyphStorage,
	shaper: uint32,
	configGlyphCount: uint32,
	idSequentialLookupMatrix: uint32[],
	sequentialLookupCount: int32,
): KbScratch {
	const result = new KbScratch(font, storage);
	result.shaper = shaper;
	result.configGlyphCount = configGlyphCount;
	result.idSequentialLookupMatrix = idSequentialLookupMatrix;
	result.sequentialLookupCount = sequentialLookupCount;

	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	result.glyphIdCount = m.kbU32(KB_BLOB_HEADER_GLYPH_COUNT);
	result.lookupSubtableCount = m.kbU32(KB_BLOB_HEADER_LOOKUP_SUBTABLE_COUNT);
	result.gposLookupIndexOffset = m.kbU32(
		KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET,
	);
	result.glyphLookupSubtableMatrix = m.kbU32(
		KB_BLOB_HEADER_GLYPH_LOOKUP_SUBTABLE_MATRIX_OFFSET,
	);
	result.lookupSubtableIndexOffsets = m.kbU32(
		KB_BLOB_HEADER_LOOKUP_SUBTABLE_INDEX_OFFSETS_OFFSET,
	);

	const gdef = m.kbBlobTableData(KB_BLOB_TABLE_ID_GDEF);
	if (
		gdef != 0 &&
		m.kbU16(gdef) == 1 &&
		m.kbU16(gdef + 2) >= 3 &&
		m.kbU32(gdef + 14) != 0
	) {
		result.gdefItemVariationStore = gdef + m.kbU32(gdef + 14);
	}

	for (let bucketIndex = 0; bucketIndex <
	sequentialLookupCount; bucketIndex++) {
		result.bucketBlocks.push([]);
	}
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

export function kbPlaceShapeScratch(
	config: KbShapeConfig,
	storage: KbGlyphStorage,
): KbScratch {
	const stageCount = config.opList.stageFeatureCounts.length as int32;
	const result = kbPlaceScratch(
		config.font,
		storage,
		config.shaper,
		config.glyphCount,
		config.idSequentialLookupMatrix,
		config.featureStageFirstLookupIndices[stageCount] as int32,
	);
	result.config = config;
	return result;
}

export function kbGlyphIncludedInLookupSubtable(
	s: KbScratch,
	gpos: boolean,
	lookupIndex: int64,
	subtableIndex: int64,
	glyph: int32,
): boolean {
	if (s.glyphLookupSubtableMatrix == 0) {
		return true;
	}

	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	const flatLookupIndex = gpos
		? lookupIndex + s.gposLookupIndexOffset
		: lookupIndex;
	const flatSubtableIndex =
		m.kbU32(s.lookupSubtableIndexOffsets + flatLookupIndex * 4) + subtableIndex;

	const id = s.storage.glyphs[glyph].id as int64;
	if (id < s.glyphIdCount) {
		const index = kbGlyphLookupMatrixIndex(
			flatSubtableIndex,
			id,
			s.glyphIdCount,
		);
		const word = m.kbU32(s.glyphLookupSubtableMatrix + index.word * 4);
		if ((word & ((1 as int64) << index.bit)) == 0) {
			return false;
		}
	}
	return true;
}

export function kbBeginLookupApplication(s: KbScratch, glyph: int32): void {
	s.lookupOnePastLastGlyph = s.storage.glyphs[glyph].next;
	s.lookupOnePastLastGlyphIndex = 0;
}

export function kbEndLookupApplication(s: KbScratch): int32 {
	return s.lookupOnePastLastGlyph;
}

export function kbSetLookupOnePastLastGlyph(
	s: KbScratch,
	index: int64,
	glyph: int32,
): void {
	if (index > (s.lookupOnePastLastGlyphIndex as int64)) {
		s.lookupOnePastLastGlyphIndex = index as uint32;
		s.lookupOnePastLastGlyph = glyph;
	}
}

export function kbNextGlyphUid(s: KbScratch): uint16 {
	s.nextGlyphUid = ((s.nextGlyphUid as int64 + 1) & 0xFFFFFFFF) as uint32;
	return (s.nextGlyphUid & 0xFFFF) as uint16;
}

export function kbGsubMutate(
	s: KbScratch,
	glyph: int32,
	currentSequentialLookupIndex: int32,
	newId: uint16,
	flags: uint32,
): void {
	s.storage.glyphs[glyph].id = newId;
	const classes = kbGlyphClasses(s.font, newId as int32);
	s.storage.glyphs[glyph].classValue = classes.classValue as uint16;
	s.storage.glyphs[glyph].markAttachmentClass =
		classes.markAttachmentClass as uint16;
	s.storage.glyphs[glyph].flags =
		(s.storage.glyphs[glyph].flags &
			~KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION) |
		flags;

	kbUnbucketGlyph(s, glyph);
	kbBucketGlyph(s, glyph, currentSequentialLookupIndex + 1);
}

export function kbFreeGlyph(s: KbScratch, glyph: int32): int32 {
	if (glyph == s.lookupOnePastLastGlyph) {
		s.lookupOnePastLastGlyph = s.storage.glyphs[glyph].next;
	}
	if (glyph == s.cluster.sentinelPrev) {
		s.cluster.sentinelPrev = s.storage.glyphs[glyph].prev;
	}
	if (glyph == s.cluster.sentinelNext) {
		s.cluster.sentinelNext = s.storage.glyphs[glyph].next;
	}

	kbUnbucketGlyph(s, glyph);

	s.storage.glyphs[s.storage.glyphs[glyph].prev].next =
		s.storage.glyphs[glyph].next;
	s.storage.glyphs[s.storage.glyphs[glyph].next].prev =
		s.storage.glyphs[glyph].prev;

	s.storage.glyphs[glyph].next = KB_FREE_GLYPH_SENTINEL;
	s.storage.glyphs[glyph].prev = s.storage.glyphs[KB_FREE_GLYPH_SENTINEL].prev;
	s.storage.glyphs[s.storage.glyphs[glyph].prev].next = glyph;
	s.storage.glyphs[KB_FREE_GLYPH_SENTINEL].prev = glyph;
	return glyph;
}
