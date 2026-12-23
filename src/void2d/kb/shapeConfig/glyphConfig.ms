import { kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GPOS, KB_BLOB_TABLE_ID_GSUB, kbBlobTableData, kbU16 } from "../blob";
import { KbFeatureOverride, KbShapeConfig } from "../config";
import { kbFeatureTagToId } from "../fontTables";
import { KbGlyphConfig } from "../glyph";
import { KB_MAX_SIMULTANEOUS_FEATURES } from "../shapeTables";
import { addFeature, enabledFeatureHits } from "./features";
import { KB_SHAPING_TABLE_GSUB, KB_SHAPING_TABLE_GPOS } from "./langsys";
import { idSequentialLookupMatrixBit, idSequentialLookupMatrixWords } from "./lookupMatrix";

function overrideValue(overrides: KbFeatureOverride[], tag: uint32): int32 | null {
	for (const override of overrides) {
		if (override.tag == tag) {
			return override.value;
		}
	}
	return null;
}

function sequentialLookupOf(
	config: KbShapeConfig,
	lookupIndex: int32,
	first: int32,
	onePastLast: int32,
): int32 | null {
	for (let index = first; index < onePastLast; index++) {
		if ((config.sequentialLookups[index].lookupIndex as int32) == lookupIndex) {
			return index;
		}
	}
	return null;
}

function overrideLookup(
	config: KbGlyphConfig,
	sequentialLookupIndex: int32,
	value: int32,
	sequentialLookupCount: int32,
): void {
	const at = idSequentialLookupMatrixBit(sequentialLookupIndex, 0, sequentialLookupCount);
	const bit = (1 as uint32) << at.bit;
	if (value == 0) {
		config.disabledLookupBits[at.word] |= bit;
		return;
	}
	config.enabledLookupBits[at.word] |= bit;
	if (
		value > 1 &&
		config.nonBinaryEnabledLookups.length < (KB_MAX_SIMULTANEOUS_FEATURES as int32)
	) {
		config.nonBinaryEnabledLookups.push({
			sequentialLookupIndex: sequentialLookupIndex & 0xFFFF,
			value: value & 0xFFFF,
		});
	}
}

export function kbPlaceGlyphConfig(
	config: KbShapeConfig,
	overrides: KbFeatureOverride[],
): KbGlyphConfig {
	const m: Span<uint8> = config.font.blob[0 .. config.font.blob.length];
	const stageCount = config.opList.stageFeatureCounts.length;
	const lookupCount = config.featureStageFirstLookupIndices[stageCount] as int32;
	const gsubLookupCount = config.featureStageFirstLookupIndices[stageCount - 1] as int32;

	const result = new KbGlyphConfig();
	const rowWords = idSequentialLookupMatrixWords(1, lookupCount);
	result.enabledLookupBits = new Array<uint32>(rowWords);
	result.disabledLookupBits = new Array<uint32>(rowWords);

	const overridden: uint64[] = [0, 0, 0, 0];
	for (const override of overrides) {
		addFeature(overridden, kbFeatureTagToId(override.tag));
	}

	for (const shapingTable of [KB_SHAPING_TABLE_GSUB, KB_SHAPING_TABLE_GPOS]) {
		const gpos = shapingTable == KB_SHAPING_TABLE_GPOS;
		const gsubGpos = m.kbBlobTableData(gpos ? KB_BLOB_TABLE_ID_GPOS : KB_BLOB_TABLE_ID_GSUB);
		if (kbGetLookupList(m, gsubGpos) == 0) {
			continue;
		}
		const first = gpos ? gsubLookupCount : 0;
		const onePastLast = gpos ? lookupCount : gsubLookupCount;

		const langsys = config.langsys[shapingTable];
		for (const hit of enabledFeatureHits(m, gsubGpos, langsys, overridden)) {
			const value = overrideValue(overrides, hit.tag);
			if (value != null) {
				const hitCount = m.kbU16(hit.feature + 2);
				for (let index = 0; index < hitCount; index++) {
					const lookupIndex = m.kbU16(hit.feature + 4 + (index as int64) * 2);
					const found = sequentialLookupOf(config, lookupIndex, first, onePastLast);
					if (found != null) {
						overrideLookup(result, found, value, lookupCount);
					}
				}
			}
		}
	}
	return result;
}
