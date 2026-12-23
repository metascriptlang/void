import { kbGetLookupList } from "../access";
import { KB_BLOB_TABLE_ID_GPOS, KB_BLOB_TABLE_ID_GSUB, kbBlobTableData, kbU16 } from "../blob";
import { KbFeatureOverride, KbShapeConfig } from "../config";
import { kbFeatureTagToId } from "../fontTables";
import { KbGlyphConfig } from "../glyph";
import { KB_MAX_SIMULTANEOUS_FEATURES } from "../shapeTables";
import { addFeature, enabledFeatureHits } from "./features";
import { KB_SHAPING_TABLE_GSUB, KB_SHAPING_TABLE_GPOS } from "./langsys";
import { kbIdSequentialLookupMatrixWord } from "./lookupMatrix";

export function kbPlaceGlyphConfig(
	config: KbShapeConfig,
	overrides: KbFeatureOverride[],
): KbGlyphConfig {
	const m: Span<uint8> = config.font.blob[0 .. config.font.blob.length];
	const result = new KbGlyphConfig();

	const stageCount = config.opList.stageFeatureCounts.length;
	const sequentialLookupCount = config
		.featureStageFirstLookupIndices[stageCount] as int64;
	const lastSequentialLookupIndex =
		sequentialLookupCount != 0 ? sequentialLookupCount - 1 : 0;
	const rowWords =
		kbIdSequentialLookupMatrixWord(
			lastSequentialLookupIndex,
			0,
			sequentialLookupCount,
		) + 1;
	for (let wordIndex: int64 = 0; wordIndex < rowWords; wordIndex++) {
		result.enabledLookupBits.push(0);
		result.disabledLookupBits.push(0);
	}

	const overridden: uint64[] = [0, 0, 0, 0];
	for (const override of overrides) {
		addFeature(overridden, kbFeatureTagToId(override.tag));
	}

	const gsubSequentialLookupCount = config
		.featureStageFirstLookupIndices[stageCount - 1] as int64;
	for (let shapingTable = 0; shapingTable < 2; shapingTable++) {
		const gsubGpos = m.kbBlobTableData(
			shapingTable == KB_SHAPING_TABLE_GSUB
				? KB_BLOB_TABLE_ID_GSUB
				: KB_BLOB_TABLE_ID_GPOS,
		);

		const gpos = shapingTable == KB_SHAPING_TABLE_GPOS;
		const firstSequentialLookupIndex: int64 = gpos
			? gsubSequentialLookupCount
			: 0;
		const onePastLastSequentialLookupIndex = gpos
			? sequentialLookupCount
			: gsubSequentialLookupCount;

		const lookupList = kbGetLookupList(m, gsubGpos);
		const hits = enabledFeatureHits(
			m,
			gsubGpos,
			config.langsys[shapingTable],
			overridden,
		);

		for (const hit of hits) {
			let found = -1;
			for (let overrideIndex = 0; overrideIndex <
			overrides.length; overrideIndex++) {
				if (overrides[overrideIndex].tag == hit.tag) {
					found = overrideIndex;
					break;
				}
			}
			if (found < 0 || lookupList == 0) {
				continue;
			}

			const overrideValue = overrides[found].value;
			const lookupCount = m.kbU16(hit.feature + 2);
			for (let lookupIndexIndex = 0; lookupIndexIndex <
			lookupCount; lookupIndexIndex++) {
				const lookupIndex = m.kbU16(
					hit.feature + 4 + (lookupIndexIndex as int64) * 2,
				);

				let foundSequentialLookupIndex: int64 = -1;
				for (let sequentialLookupIndex =
					firstSequentialLookupIndex; sequentialLookupIndex <
				onePastLastSequentialLookupIndex; sequentialLookupIndex++) {
					if (
						(config.sequentialLookups[sequentialLookupIndex as int32]
							.lookupIndex as int32) == lookupIndex
					) {
						foundSequentialLookupIndex = sequentialLookupIndex;
						break;
					}
				}

				if (foundSequentialLookupIndex >= 0) {
					const word = (foundSequentialLookupIndex / 32) as int32;
					const bit = (foundSequentialLookupIndex % 32) as uint32;
					if (overrideValue != 0) {
						result.enabledLookupBits[word] |= (1 as uint32) << bit;

						if (
							overrideValue > 1 &&
							result.nonBinaryEnabledLookups.length <
								(KB_MAX_SIMULTANEOUS_FEATURES as int32)
						) {
							result.nonBinaryEnabledLookups.push({
								sequentialLookupIndex: (foundSequentialLookupIndex &
									0xFFFF) as int32,
								value: overrideValue & 0xFFFF,
							});
						}
					} else {
						result.disabledLookupBits[word] |= (1 as uint32) << bit;
					}
				}
			}
		}
	}
	return result;
}
