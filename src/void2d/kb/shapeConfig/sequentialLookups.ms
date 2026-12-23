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
import { KbMurmur, kbMurmurAbsorb } from "./murmur";
import { containsFeature, kbSkipFlags, substitutedFeature } from "./features";
import { KB_SHAPING_TABLE_GSUB, KB_SHAPING_TABLE_GPOS, shapingTableData } from "./langsys";
import { kbIdSequentialLookupMatrixWord, idSequentialLookupMatrixBit } from "./lookupMatrix";

struct KbBakedFeature {
	indices: int64;
	count: int32;
	id: uint32;
	skipFlags: uint32;
	glyphFilter: uint32;
}

struct KbSequentialBake {
	sequentialLookups: KbSequentialLookup[];
	idSequentialLookupMatrix: uint32[];
	featureStageFirstLookupIndices: uint16[];
	glyphCount: uint32;
	lookupCount: uint32;
}

export function bakeSequentialLookups(
	font: KbFont,
	opList: KbOpList,
	features: uint64[],
	shaper: uint32,
	langsysList: int64[],
	hasVariationVector: boolean,
	normalized: int32[],
	axisCount: int32,
	murmur: KbMurmur,
): KbSequentialBake {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const shapingTables = shapingTableData(m);
	const maxAxisCount = KB_MAX_VARIATION_AXIS_COUNT as int32;

	let result: KbSequentialBake = {
		sequentialLookups: [],
		idSequentialLookupMatrix: [],
		featureStageFirstLookupIndices: [],
		glyphCount: 0,
		lookupCount: 0,
	};
	for (let stageIndex = 0; stageIndex <=
	opList.stageFeatureCounts.length; stageIndex++) {
		result.featureStageFirstLookupIndices.push(0);
	}
	if (shapingTables[0] == 0 && shapingTables[1] == 0) {
		return result;
	}

	const glyphCount = m.kbU32(KB_BLOB_HEADER_GLYPH_COUNT);
	const glyphLookupMatrix = m.kbU32(KB_BLOB_HEADER_GLYPH_LOOKUP_MATRIX_OFFSET);
	const gposLookupIndexOffset = m.kbU32(
		KB_BLOB_HEADER_GPOS_LOOKUP_INDEX_OFFSET,
	);

	let sequentialLookupCount: int64 = 0;

	for (let bakePass = 0; bakePass < 2; bakePass++) {
		let thisSequentialLookupCount: int64 = 0;
		let featureStageIndex = 0;

		for (let opIndex = 0; opIndex < opList.ops.length; opIndex++) {
			const op = opList.ops[opIndex];
			const userFeaturesAllowed =
				op == KB_OP_KIND_GSUB_FEATURES_WITH_USER ||
				op == KB_OP_KIND_GPOS_FEATURES;
			if (
				op != KB_OP_KIND_GSUB_FEATURES &&
				op != KB_OP_KIND_GSUB_FEATURES_WITH_USER &&
				op != KB_OP_KIND_GPOS_FEATURES
			) {
				continue;
			}

			const stageBase = featureStageIndex * 4;
			const stageFeatures: uint64[] = [
				opList.stageFlags[stageBase],
				opList.stageFlags[stageBase + 1],
				opList.stageFlags[stageBase + 2],
				opList.stageFlags[stageBase + 3],
			];
			const shapingTableIndex =
				op == KB_OP_KIND_GPOS_FEATURES
					? KB_SHAPING_TABLE_GPOS
					: KB_SHAPING_TABLE_GSUB;
			const gsubGpos = shapingTables[shapingTableIndex];
			const langsys = langsysList[shapingTableIndex];
			let bakedFeatureLookupIndexCount: int64 = 0;
			const baked: KbBakedFeature[] = [];

			if (gsubGpos != 0 && langsys != 0) {
				const featureList = gsubGpos + m.kbU16(gsubGpos + 6);
				let featureVariations: int64 = 0;

				if (
					m.kbU16(gsubGpos + 2) == 1 &&
					m.kbU32(gsubGpos + 10) != 0 &&
					hasVariationVector &&
					axisCount < maxAxisCount
				) {
					featureVariations = gsubGpos + m.kbU32(gsubGpos + 10);
				}

				const featureIndexCount = m.kbU16(langsys + 4);
				for (let featureIndexIndex = 0; featureIndexIndex <
				featureIndexCount; featureIndexIndex++) {
					const featureIndex = m.kbU16(
						langsys + 6 + (featureIndexIndex as int64) * 2,
					);
					const feature = kbGetFeature(m, featureList, featureIndex);
					let featureAt = feature.at;

					if (featureVariations != 0) {
						featureAt = substitutedFeature(
							m,
							featureVariations,
							normalized,
							axisCount,
							featureIndex,
							featureAt,
						);
					}

					const featureId = kbFeatureTagToId(feature.tag as uint32);
					const lookupIndexCount = m.kbU16(featureAt + 2);
					if (
						lookupIndexCount != 0 &&
						((userFeaturesAllowed && !containsFeature(features, featureId)) ||
							containsFeature(stageFeatures, featureId))
					) {
						kbMurmurAbsorb(murmur, featureAt);

						const filtered =
							shaper != KB_SHAPER_MYANMAR && featureId >= 1 && featureId <= 32;
						const glyphFilter: uint32 = filtered
							? ((1 as uint32) << (featureId - 1)) & KB_GLYPH_FEATURE_MASK
							: 0;
						baked.push({
							indices: featureAt + 4,
							count: lookupIndexCount,
							id: featureId,
							skipFlags: kbSkipFlags(featureId, shaper),
							glyphFilter,
						});
						bakedFeatureLookupIndexCount += lookupIndexCount;

						if (baked.length >= (KB_MAX_SIMULTANEOUS_FEATURES as int32)) {
							break;
						}
					}
				}

				const lookupIndicesRead: int32[] = [];
				for (let bakedIndex = 0; bakedIndex < baked.length; bakedIndex++) {
					lookupIndicesRead.push(0);
				}

				let lastLowestLookupIndex = 0xFFFF;
				let lookupIndicesLeft = bakedFeatureLookupIndexCount;
				while (lookupIndicesLeft != 0) {
					let lowestLookupIndex = 0xFFFF;

					for (let bakedIndex = 0; bakedIndex < baked.length; bakedIndex++) {
						if (lookupIndicesRead[bakedIndex] < baked[bakedIndex].count) {
							const nextIndex = m.kbU16(
								baked[bakedIndex].indices +
									(lookupIndicesRead[bakedIndex] as int64) * 2,
							);
							if (nextIndex < lowestLookupIndex) {
								lowestLookupIndex = nextIndex;
							}
						}
					}

					let glyphFilter: uint32 = 0;
					let skipFlags: uint32 = 0;
					let defaultEnabled = false;
					for (let bakedIndex = 0; bakedIndex < baked.length; bakedIndex++) {
						const bakedFeature = baked[bakedIndex];
						if (lookupIndicesRead[bakedIndex] < bakedFeature.count) {
							const nextIndex = m.kbU16(
								bakedFeature.indices +
									(lookupIndicesRead[bakedIndex] as int64) * 2,
							);
							if (nextIndex == lowestLookupIndex) {
								glyphFilter |= bakedFeature.glyphFilter;
								skipFlags |= bakedFeature.skipFlags;
								lookupIndicesRead[bakedIndex] += 1;
								lookupIndicesLeft -= 1;
								if (containsFeature(stageFeatures, bakedFeature.id)) {
									defaultEnabled = true;
								}
							}
						}
					}

					if (lowestLookupIndex != lastLowestLookupIndex) {
						if (bakePass != 0 && defaultEnabled) {
							const flatLookupIndex =
								shapingTableIndex == KB_SHAPING_TABLE_GSUB
									? lowestLookupIndex as int64
									: (lowestLookupIndex as int64) + gposLookupIndexOffset;
							for (let glyphIndex: int64 = 0; glyphIndex <
							glyphCount; glyphIndex++) {
								const index = kbGlyphLookupMatrixIndex(
									flatLookupIndex,
									glyphIndex,
									glyphCount,
								);
								const word = m.kbU32(glyphLookupMatrix + index.word * 4);
								if ((word & ((1 as int64) << index.bit)) != 0) {
									const sequentialWord = kbIdSequentialLookupMatrixWord(
										thisSequentialLookupCount,
										glyphIndex,
										sequentialLookupCount,
									);
									const sequentialBit = idSequentialLookupMatrixBit(
										thisSequentialLookupCount,
										glyphIndex,
										sequentialLookupCount,
									);
									result.idSequentialLookupMatrix[sequentialWord as int32] |=
										((1 as uint32) << (sequentialBit as uint32));
								}
							}
						}

						if (bakePass != 0) {
							result.sequentialLookups[thisSequentialLookupCount as int32] = {
								glyphFilter,
								skipFlags,
								lookupIndex: lowestLookupIndex as uint16,
							};
						}
						thisSequentialLookupCount += 1;
					}

					lastLowestLookupIndex = lowestLookupIndex;
				}
			}

			if (bakePass != 0) {
				result.featureStageFirstLookupIndices[featureStageIndex + 1] =
					(thisSequentialLookupCount & 0xFFFF) as uint16;
			}

			featureStageIndex += 1;
		}

		if (bakePass == 0) {
			sequentialLookupCount = thisSequentialLookupCount;
			for (let lookupIndex: int64 = 0; lookupIndex <
			sequentialLookupCount; lookupIndex++) {
				result.sequentialLookups.push({
					glyphFilter: 0,
					skipFlags: 0,
					lookupIndex: 0,
				});
			}

			const lastSequentialLookupIndex =
				sequentialLookupCount != 0 ? sequentialLookupCount - 1 : 0;
			const lastGlyphIndex = glyphCount != 0 ? glyphCount - 1 : 0;
			const sizeInWords =
				kbIdSequentialLookupMatrixWord(
					lastSequentialLookupIndex,
					lastGlyphIndex,
					sequentialLookupCount,
				) + 1;
			for (let wordIndex: int64 = 0; wordIndex < sizeInWords; wordIndex++) {
				result.idSequentialLookupMatrix.push(0);
			}
		}
	}

	result.glyphCount = glyphCount as uint32;
	result.lookupCount = m.kbU32(KB_BLOB_HEADER_LOOKUP_COUNT) as uint32;
	return result;
}
