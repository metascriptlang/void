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

const ZWNJ_AND_ZWJ: uint32 = KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ;

export function kbSkipFlags(featureId: uint32, shaper: uint32): uint32 {
	return match (featureId) {
		KB_FEATURE_ID_nukt |
			KB_FEATURE_ID_akhn |
			KB_FEATURE_ID_rphf |
			KB_FEATURE_ID_rkrf |
			KB_FEATURE_ID_pref |
			KB_FEATURE_ID_blwf |
			KB_FEATURE_ID_abvf |
			KB_FEATURE_ID_half |
			KB_FEATURE_ID_pstf |
			KB_FEATURE_ID_vatu |
			KB_FEATURE_ID_cjct |
			KB_FEATURE_ID_pres |
			KB_FEATURE_ID_abvs |
			KB_FEATURE_ID_blws |
			KB_FEATURE_ID_psts |
			KB_FEATURE_ID_haln |
			KB_FEATURE_ID_cfar => match (shaper) {
			KB_SHAPER_USE => KB_SKIP_FLAG_ZWNJ,
			KB_SHAPER_INDIC | KB_SHAPER_KHMER => 0,
			_ => ZWNJ_AND_ZWJ,
		},
		KB_FEATURE_ID_init => match (shaper) {
			KB_SHAPER_INDIC => 0,
			KB_SHAPER_ARABIC => KB_SKIP_FLAG_ZWNJ,
			_ => ZWNJ_AND_ZWJ,
		},
		KB_FEATURE_ID_ccmp |
			KB_FEATURE_ID_locl |
			KB_FEATURE_ID_isol |
			KB_FEATURE_ID_fina |
			KB_FEATURE_ID_fin2 |
			KB_FEATURE_ID_fin3 |
			KB_FEATURE_ID_medi |
			KB_FEATURE_ID_med2 |
			KB_FEATURE_ID_calt |
			KB_FEATURE_ID_liga |
			KB_FEATURE_ID_clig |
			KB_FEATURE_ID_rlig |
			KB_FEATURE_ID_mset => shaper == KB_SHAPER_ARABIC ? KB_SKIP_FLAG_ZWNJ : ZWNJ_AND_ZWJ,
		KB_FEATURE_ID_mark | KB_FEATURE_ID_mkmk => 0,
		_ => ZWNJ_AND_ZWJ,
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
	for (let index = 0; index < count; index++) {
		const featureIndex = m.kbU16(langsys + 6 + (index as int64) * 2);
		const feature = kbGetFeature(m, featureList, featureIndex);
		if (containsFeature(enabled, kbFeatureTagToId(feature.tag as uint32))) {
			hits.push({ tag: feature.tag as uint32, feature: feature.at });
		}
	}
	return hits;
}

function conditionHolds(
	m: Readonly<Span<uint8>>,
	condition: int64,
	normalized: int32[],
	axisCount: int32,
): boolean {
	const axisIndex = m.kbU16(condition + 2);
	if (axisIndex >= axisCount) {
		return false;
	}
	const input = normalized[axisIndex];
	return input >= m.kbS16(condition + 4) && input <= m.kbS16(condition + 6);
}

function alternateFeature(
	m: Readonly<Span<uint8>>,
	substitution: int64,
	featureIndex: int64,
): int64 {
	const count = m.kbU16(substitution + 4);
	for (let index = 0; index < count; index++) {
		const record = substitution + 6 + (index as int64) * 6;
		const recordFeatureIndex = m.kbU16(record) as int64;
		if (recordFeatureIndex == featureIndex) {
			return substitution + m.kbU32(record + 2);
		}
		if (recordFeatureIndex > featureIndex) {
			break;
		}
	}
	return 0;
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
	for (let index: int64 = 0; index < recordCount; index++) {
		const record = featureVariations + 8 + index * 8;
		const conditionSet = featureVariations + m.kbU32(record);
		const conditionCount = m.kbU16(conditionSet);
		for (let at = 0; at < conditionCount; at++) {
			const condition = conditionSet + m.kbU32(conditionSet + 2 + (at as int64) * 4);
			if (conditionHolds(m, condition, normalized, axisCount)) {
				const substitution = featureVariations + m.kbU32(record + 4);
				const alternate = alternateFeature(m, substitution, featureIndex);
				result = alternate != 0 ? alternate : result;
			}
		}
	}
	return result;
}
