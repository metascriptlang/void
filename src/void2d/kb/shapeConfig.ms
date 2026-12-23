import { kbGetLookupList } from "./access";
import { KB_BLOB_TABLE_ID_GSUB, kbBlobTableData } from "./blob";
import { KbIndicScriptProperties, KbShapeConfig } from "./config";
import {
	KB_FEATURE_TAG_blwf,
	KB_FEATURE_TAG_half,
	KB_FEATURE_TAG_locl,
	KB_FEATURE_TAG_pref,
	KB_FEATURE_TAG_pstf,
	KB_FEATURE_TAG_rclt,
	KB_FEATURE_TAG_rphf,
	KB_FEATURE_TAG_vatu,
} from "./fontTables";
import { KbFont } from "./font";
import { KbGlyph, KbGlyphStorage, kbCodepointToGlyph, kbZeroGlyph } from "./glyph";
import { KbScratch } from "./scratch";
import {
	KB_INDIC_SCRIPT_ABOVE_BASE_MATRA_POSITION,
	KB_INDIC_SCRIPT_BELOW_BASE_MATRA_POSITION,
	KB_INDIC_SCRIPT_BLWF_POST_ONLY,
	KB_INDIC_SCRIPT_REPH_ENCODING,
	KB_INDIC_SCRIPT_REPH_POSITION,
	KB_INDIC_SCRIPT_RIGHT_SIDE_MATRA_POSITION,
	KB_INDIC_SCRIPT_VIRAMA_CODEPOINT,
	KB_MAX_VARIATION_AXIS_COUNT,
	KB_OP_LIST_ARABIC_NO_RCLT,
	KB_SCRIPT_LAO,
	KB_SCRIPT_SHAPERS,
	KB_SCRIPT_THAI,
	KB_SHAPER_ARABIC,
	KB_SHAPER_OP_LISTS,
	KB_SHAPER_USE,
	KB_SKIP_FLAG_ZWJ,
	KB_SKIP_FLAG_ZWNJ,
	KB_SYLLABLE_FEATURE_SET,
	KbOpList,
} from "./shapeTables";
import { kbGetVariationInfo, kbNormalizeVariationVector } from "./shapeConfig/variations";
import { KbMurmur, murmurBegin, murmurFinalize, hashFontName } from "./shapeConfig/murmur";
import { enabledFeatureHits } from "./shapeConfig/features";
import { kbSubstitute1 } from "./shapeConfig/trialSubstitution";
import { KB_SHAPING_TABLE_GSUB, chooseLangsys } from "./shapeConfig/langsys";
import { bakeSequentialLookups } from "./shapeConfig/sequentialLookups";
export {
	kbGetVariationInfo,
	kbGetVariationAxisInfo,
	kbNormalizeVariationVector,
} from "./shapeConfig/variations";
export { kbSubstitute1, kbWouldSubstitute } from "./shapeConfig/trialSubstitution";
export { KB_SHAPING_TABLE_GSUB, KB_SHAPING_TABLE_GPOS } from "./shapeConfig/langsys";
export { kbPlaceGlyphConfig } from "./shapeConfig/glyphConfig";

struct KbSyllableFeatures {
	blwf: int64;
	pref: int64;
	pstf: int64;
	locl: int64;
	rphf: int64;
	half: int64;
	vatu: int64;
	rclt: int64;
}

function syllableFeatures(font: KbFont, langsys: int64): KbSyllableFeatures {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const gsub = m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB);
	let found: KbSyllableFeatures = {
		blwf: 0,
		pref: 0,
		pstf: 0,
		locl: 0,
		rphf: 0,
		half: 0,
		vatu: 0,
		rclt: 0,
	};
	for (const hit of enabledFeatureHits(m, gsub, langsys, KB_SYLLABLE_FEATURE_SET)) {
		match (hit.tag) {
			KB_FEATURE_TAG_blwf => {
				found.blwf = hit.feature;
			},
			KB_FEATURE_TAG_pref => {
				found.pref = hit.feature;
			},
			KB_FEATURE_TAG_pstf => {
				found.pstf = hit.feature;
			},
			KB_FEATURE_TAG_locl => {
				found.locl = hit.feature;
			},
			KB_FEATURE_TAG_rphf => {
				found.rphf = hit.feature;
			},
			KB_FEATURE_TAG_half => {
				found.half = hit.feature;
			},
			KB_FEATURE_TAG_vatu => {
				found.vatu = hit.feature;
			},
			KB_FEATURE_TAG_rclt => {
				found.rclt = hit.feature;
			},
			_ => {
			},
		};
	}
	return found;
}

function indicProperties(script: uint32): KbIndicScriptProperties {
	return {
		viramaCodepoint: KB_INDIC_SCRIPT_VIRAMA_CODEPOINT[script],
		blwfPostOnly: KB_INDIC_SCRIPT_BLWF_POST_ONLY[script],
		rephPosition: KB_INDIC_SCRIPT_REPH_POSITION[script],
		rephEncoding: KB_INDIC_SCRIPT_REPH_ENCODING[script],
		rightSideMatraPosition: KB_INDIC_SCRIPT_RIGHT_SIDE_MATRA_POSITION[script],
		aboveBaseMatraPosition: KB_INDIC_SCRIPT_ABOVE_BASE_MATRA_POSITION[script],
		belowBaseMatraPosition: KB_INDIC_SCRIPT_BELOW_BASE_MATRA_POSITION[script],
	};
}

function gsubLookupList(font: KbFont): int64 {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	return kbGetLookupList(m, m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB));
}

function localVirama(font: KbFont, viramaCodepoint: uint32, locl: int64): KbGlyph {
	if (viramaCodepoint == 0) {
		return kbZeroGlyph();
	}
	return kbSubstitute1(
		new KbScratch(font, new KbGlyphStorage()),
		gsubLookupList(font),
		locl,
		KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ,
		kbCodepointToGlyph(font, viramaCodepoint as int32, 0, 0),
		0,
	);
}

function allStageFeatures(opList: KbOpList): uint64[] {
	const features: uint64[] = [0, 0, 0, 0];
	for (let index = 0; index < opList.stageFlags.length; index++) {
		features[index % 4] |= opList.stageFlags[index];
	}
	return features;
}

export function kbPlaceShapeConfig(
	font: KbFont,
	script: uint32,
	language: uint32,
	variationVector: float32[] | null,
	blobSeed: int64,
): KbShapeConfig {
	const axisCount = kbGetVariationInfo(font).axisCount;
	let normalized: int32[] | null = null;
	if (variationVector !== null) {
		const fresh = new Array<int32>(
			Math.max(axisCount, KB_MAX_VARIATION_AXIS_COUNT as int32),
		);
		kbNormalizeVariationVector(font, variationVector, fresh);
		normalized = fresh;
	}

	const murmur = new KbMurmur();
	murmurBegin(murmur, blobSeed);
	hashFontName(font, murmur);

	const choice = chooseLangsys(font, script, language);
	const syllable = syllableFeatures(font, choice.langsys[KB_SHAPING_TABLE_GSUB]);
	const shaper = choice.indic3 ? KB_SHAPER_USE : (KB_SCRIPT_SHAPERS[script] as uint32);
	const shaperOps = KB_SHAPER_OP_LISTS[shaper];
	const opList =
		shaper == KB_SHAPER_ARABIC && syllable.rclt == 0 ? KB_OP_LIST_ARABIC_NO_RCLT : shaperOps;

	const config = new KbShapeConfig(font);
	config.script = script;
	config.language = language;
	config.langsys = choice.langsys;
	config.opList = opList;
	config.features = allStageFeatures(shaperOps);
	config.shaper = shaper;
	config.indicScriptProperties = indicProperties(script);
	config.blwf = syllable.blwf;
	config.pref = syllable.pref;
	config.pstf = syllable.pstf;
	config.locl = syllable.locl;
	config.rphf = syllable.rphf;
	config.half = syllable.half;
	config.vatu = syllable.vatu;

	config.virama = localVirama(
		font,
		config.indicScriptProperties.viramaCodepoint,
		syllable.locl,
	);
	if (script == KB_SCRIPT_THAI || script == KB_SCRIPT_LAO) {
		const thai = script == KB_SCRIPT_THAI;
		config.nikhahit = kbCodepointToGlyph(font, thai ? 0xE4D : 0xECD, 0, 0);
		config.saraAa = kbCodepointToGlyph(font, thai ? 0xE32 : 0xEB2, 0, 0);
	}
	config.dottedCircle = kbCodepointToGlyph(font, 0x25CC, 0, 0);
	config.whitespace = kbCodepointToGlyph(font, 0x20, 0, 0);

	const bake = bakeSequentialLookups(
		font,
		{
			opList,
			features: config.features,
			shaper,
			langsys: choice.langsys,
			normalized,
			axisCount,
		},
		murmur,
	);
	config.uid[0] = murmurFinalize(murmur);
	config.glyphCount = bake.glyphCount;
	config.lookupCount = bake.lookupCount;
	config.featureStageFirstLookupIndices = bake.featureStageFirstLookupIndices;
	config.sequentialLookups = bake.sequentialLookups;
	config.idSequentialLookupMatrix = bake.idSequentialLookupMatrix;
	return config;
}
