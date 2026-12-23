import { KbShapeConfig } from "../config";
import { KbFont } from "../font";
import { KbGlyphList, KbGlyphStorage } from "../glyph";

export const KB_LOOKUP_STACK_SIZE: int32 = 32;

export struct KbBucketed {
	glyph: int32;
	sortKey: uint32;
	featureValue: uint16;
}

export struct KbGsubFrame {
	inputGlyph: int32;
	startIndex: uint32;
	lookupIndex: int32;
	subtableIndex: int32;
	records: int64;
	recordCount: int32;
	recordIndex: int32;
}

export function kbLookupFrame(inputGlyph: int32, lookupIndex: int32): KbGsubFrame {
	return {
		inputGlyph,
		startIndex: 0,
		lookupIndex,
		subtableIndex: 0,
		records: 0,
		recordCount: 0,
		recordIndex: 0,
	};
}

function emptyLookupStack(): KbGsubFrame[] {
	const frames: KbGsubFrame[] = [];
	for (let i = 0; i < KB_LOOKUP_STACK_SIZE; i++) {
		frames.push(kbLookupFrame(0, 0));
	}
	return frames;
}

export class KbScratch {
	font: KbFont;
	storage: KbGlyphStorage;

	shaper: uint32 = 0;
	configGlyphCount: uint32 = 0;
	sequentialLookupCount: int32 = 0;
	idSequentialLookupMatrix: uint32[] = [];

	glyphIdCount: int64 = 0;
	lookupSubtableCount: int64 = 0;
	gposLookupIndexOffset: int64 = 0;
	glyphLookupSubtableMatrix: int64 = 0;
	lookupSubtableIndexOffsets: int64 = 0;
	gdefItemVariationStore: int64 = 0;
	variationVectorNormalized: int32[] = [];
	hasVariationVector: boolean = false;

	blockEntries: KbBucketed[] = [];
	blockCounts: int32[] = [];
	bucketBlocks: int32[][] = [];
	freeBlocks: int32[] = [];

	cluster: KbGlyphList = {
		sentinelPrev: 0,
		sentinelNext: 0,
		oneBeforeFirst: 0,
		onePastLast: 0,
	};
	lookupOnePastLastGlyph: int32 = 0;
	lookupOnePastLastGlyphIndex: uint32 = 0;
	nextGlyphUid: uint32 = 0;

	frames: KbGsubFrame[] = emptyLookupStack();
	frameCount: int32 = 0;

	config: KbShapeConfig | null = null;
	realCluster: boolean = false;
	clusterAtStartOfWord: boolean = false;
	ip: uint32 = 0;
	opKind: uint8 = 0;
	runDirection: uint32 = 0;
	sequentialLookupIndexIndex: uint32 = 0;
	featureStagesRead: uint32 = 0;

	constructor(font: KbFont, storage: KbGlyphStorage) {
		this.font = font;
		this.storage = storage;
	}
}
