import { kbBeginCluster, kbEndCluster } from "./cluster";
import { KbShapeConfig } from "./config";
import { KB_GLYPH_SENTINEL, kbPopGlyphList, kbPushGlyphList } from "./glyph";
import {
	kbBeginGsub,
	kbGposFeatures,
	kbGposMetrics,
	kbGsubFeatures,
	kbPostGposFixup,
} from "./ops";
import {
	kbFlagJoiningLetters,
	kbNormalize,
	kbNormalizeHangul,
	kbPreNormalizeDottedCircles,
} from "./normalize";
import {
	KbScratch,
	kbBucketGlyph,
	kbFreeGlyphBucket,
	kbUnbucketGlyph,
} from "./scratch";
import {
	KB_OP_KIND_BEGIN_CLUSTER,
	KB_OP_KIND_BEGIN_GSUB,
	KB_OP_KIND_END,
	KB_OP_KIND_END_CLUSTER,
	KB_OP_KIND_END_SYLLABLE,
	KB_OP_KIND_FLAG_JOINING_LETTERS,
	KB_OP_KIND_GPOS_FEATURES,
	KB_OP_KIND_GPOS_METRICS,
	KB_OP_KIND_GSUB_FEATURES,
	KB_OP_KIND_GSUB_FEATURES_WITH_USER,
	KB_OP_KIND_NORMALIZE,
	KB_OP_KIND_NORMALIZE_HANGUL,
	KB_OP_KIND_POST_GPOS_FIXUP,
	KB_OP_KIND_PRE_NORMALIZE_DOTTED_CIRCLES,
	KB_UNICODE_FLAG_PART_OF_WORD,
} from "./shapeTables";

type KbObserver = ((s: KbScratch) => void) | null;

function step(observe: KbObserver, s: KbScratch): void {
	if (observe != null) {
		observe(s);
	}
}

function readOp(s: KbScratch, end: uint8): boolean {
	const config = s.config;
	if (config == null || s.ip >= (config.opList.ops.length as uint32)) {
		return false;
	}
	const kind = config.opList.ops[s.ip as int32];
	s.ip += 1;
	s.opKind = match (kind) {
		KB_OP_KIND_GSUB_FEATURES_WITH_USER => KB_OP_KIND_GSUB_FEATURES,
		_ => kind,
	};
	if (s.opKind == KB_OP_KIND_GSUB_FEATURES || s.opKind == KB_OP_KIND_GPOS_FEATURES) {
		s.featureStagesRead += 1;
	}
	return kind != end;
}

function executeOp(s: KbScratch, m: Span<uint8>): void {
	const config = s.config;
	if (config == null) {
		return;
	}

	match (s.opKind) {
		KB_OP_KIND_PRE_NORMALIZE_DOTTED_CIRCLES => {
			kbPreNormalizeDottedCircles(s, config);
		},
		KB_OP_KIND_NORMALIZE => {
			kbNormalize(s, config);
		},
		KB_OP_KIND_NORMALIZE_HANGUL => {
			kbNormalizeHangul(s, config);
		},
		KB_OP_KIND_BEGIN_GSUB => {
			kbBeginGsub(s);
		},
		KB_OP_KIND_GSUB_FEATURES => {
			kbGsubFeatures(s, m, config);
		},
		KB_OP_KIND_FLAG_JOINING_LETTERS => {
			kbFlagJoiningLetters(s);
		},
		KB_OP_KIND_GPOS_METRICS => {
			kbGposMetrics(s, m, config);
		},
		KB_OP_KIND_GPOS_FEATURES => {
			kbGposFeatures(s, m, config);
		},
		KB_OP_KIND_POST_GPOS_FIXUP => {
			kbPostGposFixup(s, config);
		},
		_ => {
		},
	};
}

function executeOpsUntil(
	s: KbScratch,
	m: Span<uint8>,
	end: uint8,
	observe: KbObserver,
): void {
	while (readOp(s, end)) {
		executeOp(s, m);
		step(observe, s);
	}
}

function freeBucketsFrom(s: KbScratch, first: int32): void {
	for (let lookupIndex = first; lookupIndex < s.sequentialLookupCount; lookupIndex++) {
		kbFreeGlyphBucket(s, lookupIndex);
	}
}

function bucketActiveGlyphs(s: KbScratch, firstLookupIndex: int32): void {
	const glyphs = s.storage.glyphs;
	let glyph = glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (!kbBucketGlyph(s, glyph, firstLookupIndex)) {
			kbUnbucketGlyph(s, glyph);
		}
		glyph = glyphs[glyph].next;
	}
}

function shapeCluster(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
	firstGlyph: int32,
	observe: KbObserver,
): int32 {
	const storage = s.storage;
	const glyphs = storage.glyphs;
	const firstLookupIndex = s.sequentialLookupIndexIndex as int32;

	const oneBeforeFirst = glyphs[firstGlyph].prev;
	const onePastLast = kbBeginCluster(s, m, config, firstGlyph);
	step(observe, s);

	const last = glyphs[onePastLast].prev;
	const wordBreak = (glyphs[last].unicodeFlags & KB_UNICODE_FLAG_PART_OF_WORD) == 0;
	s.cluster = kbPushGlyphList(storage, glyphs[oneBeforeFirst].next, last);
	bucketActiveGlyphs(s, firstLookupIndex);

	executeOpsUntil(s, m, KB_OP_KIND_END_CLUSTER, observe);
	kbEndCluster(s, config);
	step(observe, s);
	executeOpsUntil(s, m, KB_OP_KIND_END_SYLLABLE, observe);

	glyphs[glyphs[KB_GLYPH_SENTINEL].next].prev = s.cluster.oneBeforeFirst;
	glyphs[glyphs[KB_GLYPH_SENTINEL].prev].next = s.cluster.onePastLast;
	const nextGlyph = s.cluster.onePastLast;
	kbPopGlyphList(storage, s.cluster);
	s.clusterAtStartOfWord = wordBreak;
	return nextGlyph;
}

function shapeClusters(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
	observe: KbObserver,
): void {
	const clusterIp = s.ip;
	const clusterFeatureStagesRead = s.featureStagesRead;
	const clusterLookupIndexIndex = s.sequentialLookupIndexIndex;
	let topLevelGlyph = s.storage.glyphs[KB_GLYPH_SENTINEL].next;

	freeBucketsFrom(s, clusterLookupIndexIndex as int32);
	s.clusterAtStartOfWord = true;
	while (topLevelGlyph != KB_GLYPH_SENTINEL) {
		s.ip = clusterIp;
		s.featureStagesRead = clusterFeatureStagesRead;
		s.sequentialLookupIndexIndex = clusterLookupIndexIndex;
		topLevelGlyph = shapeCluster(s, m, config, topLevelGlyph, observe);
	}
}

// kbts__ShapeDirect. The blob view is a parameter because the engine rewrites the scratch while it
// is read, and the language refuses a view taken from the config inside the same function.
function shapeDirect(
	s: KbScratch,
	m: Span<uint8>,
	runDirection: uint32,
	variationVectorNormalized: int32[] | null,
	observe: KbObserver,
): void {
	s.variationVectorNormalized = variationVectorNormalized ?? [];
	s.hasVariationVector = variationVectorNormalized != null;

	const config = s.config;
	if (config == null || s.storage.glyphs[KB_GLYPH_SENTINEL].next == KB_GLYPH_SENTINEL) {
		return;
	}

	s.ip = 0;
	s.featureStagesRead = 0;
	s.opKind = 0;
	s.runDirection = runDirection;
	s.nextGlyphUid = 0;
	s.sequentialLookupIndexIndex = 0;
	freeBucketsFrom(s, 0);

	executeOpsUntil(s, m, KB_OP_KIND_BEGIN_CLUSTER, observe);
	if (s.opKind == KB_OP_KIND_BEGIN_CLUSTER) {
		shapeClusters(s, m, config, observe);
		executeOpsUntil(s, m, KB_OP_KIND_END, observe);
	}
}

export function kbShapeDirect(
	s: KbScratch,
	m: Span<uint8>,
	runDirection: uint32,
	variationVectorNormalized: int32[] | null,
): void {
	shapeDirect(s, m, runDirection, variationVectorNormalized, null);
}

// The same run, calling observe after every op and cluster step, so a test sees each intermediate
// state.
export function kbShapeDirectObserved(
	s: KbScratch,
	m: Span<uint8>,
	runDirection: uint32,
	variationVectorNormalized: int32[] | null,
	observe: (s: KbScratch) => void,
): void {
	shapeDirect(s, m, runDirection, variationVectorNormalized, observe);
}
