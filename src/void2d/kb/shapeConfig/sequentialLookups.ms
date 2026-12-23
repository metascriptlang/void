import { kbGetFeature } from "../access";
import {
	KB_BLOB_HEADER_GLYPH_COUNT,
	KB_BLOB_HEADER_GLYPH_LOOKUP_MATRIX_OFFSET,
	KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET,
	KB_BLOB_HEADER_LOOKUP_COUNT,
	kbGlyphLookupMatrixIndex,
	kbU16,
	kbU32,
} from "../blob";
import { KbSequentialLookup } from "../config";
import { kbFeatureTagToId } from "../fontTables";
import { KbFont } from "../font";
import {
	KB_GLYPH_FEATURE_MASK,
	KB_MAX_SIMULTANEOUS_FEATURES,
	KB_MAX_VARIATION_AXIS_COUNT,
	KB_OP_KIND_GPOS_FEATURES,
	KB_OP_KIND_GSUB_FEATURES,
	KB_OP_KIND_GSUB_FEATURES_WITH_USER,
	KB_SHAPER_MYANMAR,
	KbOpList,
} from "../shapeTables";
import { containsFeature, kbSkipFlags, substitutedFeature } from "./features";
import { KB_SHAPING_TABLE_GPOS, KB_SHAPING_TABLE_GSUB, shapingTableData } from "./langsys";
import { idSequentialLookupMatrixBit, idSequentialLookupMatrixWords } from "./lookupMatrix";
import { KbMurmur, kbMurmurAbsorb } from "./murmur";

export struct KbBakeRequest {
	opList: KbOpList;
	features: uint64[];
	shaper: uint32;
	langsys: int64[];
	normalized: int32[] | null;
	axisCount: int32;
}

export struct KbSequentialBake {
	sequentialLookups: KbSequentialLookup[];
	idSequentialLookupMatrix: uint32[];
	featureStageFirstLookupIndices: uint16[];
	glyphCount: uint32;
	lookupCount: uint32;
}

struct KbStage {
	op: uint8;
	features: uint64[];
}

struct KbBakedFeature {
	at: int64;
	count: int32;
	skipFlags: uint32;
	glyphFilter: uint32;
	onByDefault: boolean;
	read: int32;
}

struct KbMergedLookup {
	lookupIndex: int32;
	glyphFilter: uint32;
	skipFlags: uint32;
	onByDefault: boolean;
}

struct KbDefaultLookup {
	flatIndex: int64;
	sequentialIndex: int64;
}

function featureStages(opList: KbOpList): KbStage[] {
	const stages: KbStage[] = [];
	for (const op of opList.ops) {
		if (
			op == KB_OP_KIND_GSUB_FEATURES ||
			op == KB_OP_KIND_GSUB_FEATURES_WITH_USER ||
			op == KB_OP_KIND_GPOS_FEATURES
		) {
			const flagsAt = stages.length * 4;
			stages.push({ op, features: opList.stageFlags.slice(flagsAt, flagsAt + 4) });
		}
	}
	return stages;
}

function shapingTableOf(stage: KbStage): int32 {
	return stage.op == KB_OP_KIND_GPOS_FEATURES ? KB_SHAPING_TABLE_GPOS : KB_SHAPING_TABLE_GSUB;
}

function featureVariationsOf(
	m: Readonly<Span<uint8>>,
	gsubGpos: int64,
	axisCount: int32,
): int64 {
	const varies =
		m.kbU16(gsubGpos + 2) == 1 &&
		m.kbU32(gsubGpos + 10) != 0 &&
		axisCount < (KB_MAX_VARIATION_AXIS_COUNT as int32);
	return varies ? gsubGpos + m.kbU32(gsubGpos + 10) : 0;
}

function glyphFilterOf(featureId: uint32, shaper: uint32): uint32 {
	const filtered = shaper != KB_SHAPER_MYANMAR && featureId >= 1 && featureId <= 32;
	return filtered ? ((1 as uint32) << (featureId - 1)) & KB_GLYPH_FEATURE_MASK : 0;
}

function bakedFeatures(
	m: Readonly<Span<uint8>>,
	request: KbBakeRequest,
	gsubGpos: int64,
	stage: KbStage,
): KbBakedFeature[] {
	const baked: KbBakedFeature[] = [];
	const langsys = request.langsys[shapingTableOf(stage)];
	if (gsubGpos == 0 || langsys == 0) {
		return baked;
	}

	const takesUserFeatures = stage.op != KB_OP_KIND_GSUB_FEATURES;
	const featureList = gsubGpos + m.kbU16(gsubGpos + 6);
	const normalized = request.normalized;
	const featureVariations =
		normalized != null ? featureVariationsOf(m, gsubGpos, request.axisCount) : 0;

	const featureCount = m.kbU16(langsys + 4);
	for (let index = 0; index < featureCount; index++) {
		const featureIndex = m.kbU16(langsys + 6 + (index as int64) * 2);
		const feature = kbGetFeature(m, featureList, featureIndex);
		const at =
			normalized != null && featureVariations != 0
				? substitutedFeature(
						m,
						featureVariations,
						normalized,
						request.axisCount,
						featureIndex,
						feature.at,
					)
				: feature.at;

		const id = kbFeatureTagToId(feature.tag as uint32);
		const count = m.kbU16(at + 2);
		const onByDefault = containsFeature(stage.features, id);
		const wanted =
			onByDefault || (takesUserFeatures && !containsFeature(request.features, id));
		if (count != 0 && wanted) {
			baked.push({
				at,
				count,
				skipFlags: kbSkipFlags(id, request.shaper),
				glyphFilter: glyphFilterOf(id, request.shaper),
				onByDefault,
				read: 0,
			});
			if (baked.length >= (KB_MAX_SIMULTANEOUS_FEATURES as int32)) {
				break;
			}
		}
	}
	return baked;
}

function nextLookupIndex(m: Readonly<Span<uint8>>, feature: Readonly<KbBakedFeature>): int32 {
	return feature.read < feature.count
		? m.kbU16(feature.at + 4 + (feature.read as int64) * 2)
		: 0x10000;
}

function mergeLookups(m: Readonly<Span<uint8>>, baked: KbBakedFeature[]): KbMergedLookup[] {
	const merged: KbMergedLookup[] = [];
	let left: int32 = 0;
	for (const feature of baked) {
		left += feature.count;
	}

	let lastLowest: int32 = 0xFFFF;
	while (left != 0) {
		let lowest: int32 = 0xFFFF;
		for (const feature of baked) {
			lowest = Math.min(lowest, nextLookupIndex(m, feature));
		}

		let lookup: KbMergedLookup = {
			lookupIndex: lowest,
			glyphFilter: 0,
			skipFlags: 0,
			onByDefault: false,
		};
		for (let i = 0; i < baked.length; i++) {
			if (nextLookupIndex(m, baked[i]) == lowest) {
				lookup.glyphFilter |= baked[i].glyphFilter;
				lookup.skipFlags |= baked[i].skipFlags;
				lookup.onByDefault = lookup.onByDefault || baked[i].onByDefault;
				baked[i].read += 1;
				left -= 1;
			}
		}
		if (lowest != lastLowest) {
			merged.push(lookup);
		}
		lastLowest = lowest;
	}
	return merged;
}

function enableForCoveredGlyphs(
	m: Readonly<Span<uint8>>,
	matrix: uint32[],
	lookup: Readonly<KbDefaultLookup>,
	sequentialLookupCount: int64,
): void {
	const glyphCount = m.kbU32(KB_BLOB_HEADER_GLYPH_COUNT);
	const glyphLookupMatrix = m.kbU32(KB_BLOB_HEADER_GLYPH_LOOKUP_MATRIX_OFFSET);
	for (let glyphIndex: int64 = 0; glyphIndex < glyphCount; glyphIndex++) {
		const index = kbGlyphLookupMatrixIndex(lookup.flatIndex, glyphIndex, glyphCount);
		const word = m.kbU32(glyphLookupMatrix + index.word * 4);
		if ((word & ((1 as int64) << index.bit)) != 0) {
			const to = idSequentialLookupMatrixBit(
				lookup.sequentialIndex,
				glyphIndex,
				sequentialLookupCount,
			);
			matrix[to.word] |= (1 as uint32) << to.bit;
		}
	}
}

export function bakeSequentialLookups(
	font: KbFont,
	request: KbBakeRequest,
	murmur: KbMurmur,
): KbSequentialBake {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const shapingTables = shapingTableData(m);
	const stages = featureStages(request.opList);
	let result: KbSequentialBake = {
		sequentialLookups: [],
		idSequentialLookupMatrix: [],
		featureStageFirstLookupIndices: new Array<uint16>(stages.length + 1),
		glyphCount: 0,
		lookupCount: 0,
	};
	if (shapingTables[0] == 0 && shapingTables[1] == 0) {
		return result;
	}

	const defaultLookups: KbDefaultLookup[] = [];
	const featuresRead: int64[] = [];
	for (let stageIndex = 0; stageIndex < stages.length; stageIndex++) {
		const table = shapingTableOf(stages[stageIndex]);
		const baked = bakedFeatures(m, request, shapingTables[table], stages[stageIndex]);
		for (const feature of baked) {
			featuresRead.push(feature.at);
		}

		const flatBase: int64 =
			table == KB_SHAPING_TABLE_GPOS ? m.kbU32(KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET) : 0;
		for (const lookup of mergeLookups(m, baked)) {
			if (lookup.onByDefault) {
				defaultLookups.push({
					flatIndex: flatBase + lookup.lookupIndex,
					sequentialIndex: result.sequentialLookups.length as int64,
				});
			}
			result.sequentialLookups.push({
				glyphFilter: lookup.glyphFilter,
				skipFlags: lookup.skipFlags,
				lookupIndex: lookup.lookupIndex as uint16,
			});
		}
		result.featureStageFirstLookupIndices[stageIndex + 1] =
			(result.sequentialLookups.length & 0xFFFF) as uint16;
	}

	// The C bakes in two passes, one to count and one to write, and both feed the config's id.
	for (let pass = 0; pass < 2; pass++) {
		for (const at of featuresRead) {
			kbMurmurAbsorb(murmur, at);
		}
	}

	const glyphCount = m.kbU32(KB_BLOB_HEADER_GLYPH_COUNT);
	const lookupCount = result.sequentialLookups.length as int64;
	result.idSequentialLookupMatrix = new Array<uint32>(
		idSequentialLookupMatrixWords(glyphCount, lookupCount),
	);
	for (const lookup of defaultLookups) {
		enableForCoveredGlyphs(m, result.idSequentialLookupMatrix, lookup, lookupCount);
	}
	result.glyphCount = glyphCount as uint32;
	result.lookupCount = m.kbU32(KB_BLOB_HEADER_LOOKUP_COUNT) as uint32;
	return result;
}
