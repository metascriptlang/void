import { kbGetFeature } from "../access";
import { kbS16, kbU16, kbU32 } from "../blob";
import {
	KB_FEATURE_ID_abvf,
	KB_FEATURE_ID_abvs,
	KB_FEATURE_ID_akhn,
	KB_FEATURE_ID_blwf,
	KB_FEATURE_ID_blws,
	KB_FEATURE_ID_calt,
	KB_FEATURE_ID_ccmp,
	KB_FEATURE_ID_cfar,
	KB_FEATURE_ID_cjct,
	KB_FEATURE_ID_clig,
	KB_FEATURE_ID_fin2,
	KB_FEATURE_ID_fin3,
	KB_FEATURE_ID_fina,
	KB_FEATURE_ID_half,
	KB_FEATURE_ID_haln,
	KB_FEATURE_ID_init,
	KB_FEATURE_ID_isol,
	KB_FEATURE_ID_liga,
	KB_FEATURE_ID_locl,
	KB_FEATURE_ID_mark,
	KB_FEATURE_ID_med2,
	KB_FEATURE_ID_medi,
	KB_FEATURE_ID_mkmk,
	KB_FEATURE_ID_mset,
	KB_FEATURE_ID_nukt,
	KB_FEATURE_ID_pref,
	KB_FEATURE_ID_pres,
	KB_FEATURE_ID_psts,
	KB_FEATURE_ID_pstf,
	KB_FEATURE_ID_rkrf,
	KB_FEATURE_ID_rlig,
	KB_FEATURE_ID_rphf,
	KB_FEATURE_ID_vatu,
	kbFeatureTagToId,
} from "../fontTables";
import {
	KB_SHAPER_ARABIC,
	KB_SHAPER_INDIC,
	KB_SHAPER_KHMER,
	KB_SHAPER_USE,
	KB_SKIP_FLAG_ZWJ,
	KB_SKIP_FLAG_ZWNJ,
} from "../shapeTables";

export struct KbFeatureHit {
	tag: uint32;
	feature: int64;
}

export function containsFeature(set: uint64[], id: uint32): boolean {
	return (
		(set[(id >> 6) as int32] & ((1 as uint64) << ((id & 63) as uint64))) != 0
	);
}

export function addFeature(set: uint64[], id: uint32): void {
	set[(id >> 6) as int32] |= (1 as uint64) << ((id & 63) as uint64);
}

export function kbSkipFlags(featureId: uint32, shaper: uint32): uint32 {
	match (featureId) {
		KB_FEATURE_ID_nukt | KB_FEATURE_ID_akhn | KB_FEATURE_ID_rphf | KB_FEATURE_ID_rkrf | KB_FEATURE_ID_pref | KB_FEATURE_ID_blwf | KB_FEATURE_ID_abvf | KB_FEATURE_ID_half | KB_FEATURE_ID_pstf | KB_FEATURE_ID_vatu | KB_FEATURE_ID_cjct | KB_FEATURE_ID_pres | KB_FEATURE_ID_abvs | KB_FEATURE_ID_blws | KB_FEATURE_ID_psts | KB_FEATURE_ID_haln | KB_FEATURE_ID_cfar => {
			if (shaper == KB_SHAPER_USE) {
				return KB_SKIP_FLAG_ZWNJ;
			}
			if (shaper == KB_SHAPER_INDIC || shaper == KB_SHAPER_KHMER) {
				return 0;
			}
			return KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ;
		},
		KB_FEATURE_ID_init => {
			if (shaper == KB_SHAPER_INDIC) {
				return 0;
			}
			if (shaper == KB_SHAPER_ARABIC) {
				return KB_SKIP_FLAG_ZWNJ;
			}
			return KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ;
		},
		KB_FEATURE_ID_ccmp | KB_FEATURE_ID_locl | KB_FEATURE_ID_isol | KB_FEATURE_ID_fina | KB_FEATURE_ID_fin2 | KB_FEATURE_ID_fin3 | KB_FEATURE_ID_medi | KB_FEATURE_ID_med2 | KB_FEATURE_ID_calt | KB_FEATURE_ID_liga | KB_FEATURE_ID_clig | KB_FEATURE_ID_rlig | KB_FEATURE_ID_mset => {
			if (shaper == KB_SHAPER_ARABIC) {
				return KB_SKIP_FLAG_ZWNJ;
			}
			return KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ;
		},
		KB_FEATURE_ID_mark | KB_FEATURE_ID_mkmk => {
			return 0;
		},
		_ => {
			return KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ;
		},
	};
}

export function enabledFeatureHits(
	m: Readonly<Span<uint8>>,
	gsubGpos: int64,
	langsys: int64,
	enabled: uint64[],
): KbFeatureHit[] {
	const hits: KbFeatureHit[] = [];
	if (gsubGpos == 0 || langsys == 0) {
		return hits;
	}

	const featureList = gsubGpos + m.kbU16(gsubGpos + 6);
	const count = m.kbU16(langsys + 4);
	for (let featureIndexIndex = 0; featureIndexIndex <
	count; featureIndexIndex++) {
		const featureIndex = m.kbU16(
			langsys + 6 + (featureIndexIndex as int64) * 2,
		);
		const feature = kbGetFeature(m, featureList, featureIndex);
		if (containsFeature(enabled, kbFeatureTagToId(feature.tag as uint32))) {
			hits.push({ tag: feature.tag as uint32, feature: feature.at });
		}
	}
	return hits;
}

export function substitutedFeature(
	m: Readonly<Span<uint8>>,
	featureVariations: int64,
	normalized: int32[],
	axisCount: int32,
	featureIndex: int64,
	feature: int64,
): int64 {
	let result = feature;
	const recordCount = m.kbU32(featureVariations + 4);
	for (let variationIndex: int64 = 0; variationIndex <
	recordCount; variationIndex++) {
		const record = featureVariations + 8 + variationIndex * 8;
		const conditionSet = featureVariations + m.kbU32(record);
		const conditionCount = m.kbU16(conditionSet);

		for (let conditionIndex = 0; conditionIndex <
		conditionCount; conditionIndex++) {
			const condition =
				conditionSet +
				m.kbU32(conditionSet + 2 + (conditionIndex as int64) * 4);
			const axisIndex = m.kbU16(condition + 2);

			if (axisIndex < axisCount) {
				const input = normalized[axisIndex];
				if (
					input >= m.kbS16(condition + 4) && input <= m.kbS16(condition + 6)
				) {
					const substitution = featureVariations + m.kbU32(record + 4);
					const substitutionCount = m.kbU16(substitution + 4);

					for (let substitutionIndex = 0; substitutionIndex <
					substitutionCount; substitutionIndex++) {
						const substitutionRecord =
							substitution + 6 + (substitutionIndex as int64) * 6;
						const recordFeatureIndex = m.kbU16(substitutionRecord) as int64;

						if (recordFeatureIndex == featureIndex) {
							result = substitution + m.kbU32(substitutionRecord + 2);
							break;
						} else if (recordFeatureIndex > featureIndex) {
							break;
						}
					}
				}
			}
		}
	}
	return result;
}
