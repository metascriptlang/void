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
import { KbGlyphStorage, kbCodepointToGlyph, kbZeroGlyph } from "./glyph";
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
} from "./shapeTables";
import { kbGetVariationInfo, kbNormalizeVariationVector } from "./shapeConfig/variations";
import { KbMurmur, murmurBegin, murmurFinalize, hashFontName } from "./shapeConfig/murmur";
import { KbFeatureHit, enabledFeatureHits } from "./shapeConfig/features";
import { kbDummyScratch, kbSubstitute1 } from "./shapeConfig/trialSubstitution";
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

function tableLookupList(font: KbFont, tableId: int32): int64 {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	return kbGetLookupList(m, m.kbBlobTableData(tableId));
}

function syllableFeatureHits(font: KbFont, langsys: int64): KbFeatureHit[] {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	return enabledFeatureHits(
		m,
		m.kbBlobTableData(KB_BLOB_TABLE_ID_GSUB),
		langsys,
		KB_SYLLABLE_FEATURE_SET,
	);
}

export function kbPlaceShapeConfig(
	font: KbFont,
	script: uint32,
	language: uint32,
	variationVector: float32[] | null,
	blobSeed: int64,
): KbShapeConfig {
	const axisCount = kbGetVariationInfo(font).axisCount;
	const maxAxisCount = KB_MAX_VARIATION_AXIS_COUNT as int32;
	const normalized: int32[] = [];
	for (let axisIndex = 0; axisIndex <
	(axisCount > maxAxisCount ? axisCount : maxAxisCount); axisIndex++) {
		normalized.push(0);
	}
	if (variationVector !== null) {
		kbNormalizeVariationVector(font, variationVector, normalized);
	}

	const murmur = new KbMurmur();
	murmurBegin(murmur, blobSeed);
	hashFontName(font, murmur);

	const choice = chooseLangsys(font, script, language);
	const indicScriptProperties: KbIndicScriptProperties = {
		viramaCodepoint: KB_INDIC_SCRIPT_VIRAMA_CODEPOINT[script],
		blwfPostOnly: KB_INDIC_SCRIPT_BLWF_POST_ONLY[script],
		rephPosition: KB_INDIC_SCRIPT_REPH_POSITION[script],
		rephEncoding: KB_INDIC_SCRIPT_REPH_ENCODING[script],
		rightSideMatraPosition: KB_INDIC_SCRIPT_RIGHT_SIDE_MATRA_POSITION[script],
		aboveBaseMatraPosition: KB_INDIC_SCRIPT_ABOVE_BASE_MATRA_POSITION[script],
		belowBaseMatraPosition: KB_INDIC_SCRIPT_BELOW_BASE_MATRA_POSITION[script],
	};
	const shaper = choice.indic3
		? KB_SHAPER_USE
		: (KB_SCRIPT_SHAPERS[script] as uint32);
	let opList = KB_SHAPER_OP_LISTS[shaper];

	const features: uint64[] = [0, 0, 0, 0];
	for (let stageIndex = 0; stageIndex <
	opList.stageFeatureCounts.length; stageIndex++) {
		for (let wordIndex = 0; wordIndex < 4; wordIndex++) {
			features[wordIndex] |= opList.stageFlags[stageIndex * 4 + wordIndex];
		}
	}

	let blwf: int64 = 0;
	let pref: int64 = 0;
	let pstf: int64 = 0;
	let locl: int64 = 0;
	let rphf: int64 = 0;
	let half: int64 = 0;
	let vatu: int64 = 0;
	let rclt: int64 = 0;
	for (const hit of syllableFeatureHits(
		font,
		choice.langsys[KB_SHAPING_TABLE_GSUB],
	)) {
		match (hit.tag) {
			KB_FEATURE_TAG_blwf => {
				blwf = hit.feature;
			},
			KB_FEATURE_TAG_pref => {
				pref = hit.feature;
			},
			KB_FEATURE_TAG_pstf => {
				pstf = hit.feature;
			},
			KB_FEATURE_TAG_locl => {
				locl = hit.feature;
			},
			KB_FEATURE_TAG_rphf => {
				rphf = hit.feature;
			},
			KB_FEATURE_TAG_half => {
				half = hit.feature;
			},
			KB_FEATURE_TAG_vatu => {
				vatu = hit.feature;
			},
			KB_FEATURE_TAG_rclt => {
				rclt = hit.feature;
			},
			_ => {
			},
		};
	}

	if (shaper == KB_SHAPER_ARABIC && rclt == 0) {
		opList = KB_OP_LIST_ARABIC_NO_RCLT;
	}

	let virama = kbZeroGlyph();
	if (indicScriptProperties.viramaCodepoint != 0) {
		const dummyStorage = new KbGlyphStorage();
		const dummy = kbDummyScratch(font, dummyStorage);
		const base = kbCodepointToGlyph(
			font,
			indicScriptProperties.viramaCodepoint as int32,
			0,
			0,
		);
		virama = kbSubstitute1(
			dummy,
			tableLookupList(font, KB_BLOB_TABLE_ID_GSUB),
			locl,
			KB_SKIP_FLAG_ZWNJ | KB_SKIP_FLAG_ZWJ,
			base,
			0,
		);
	}

	let nikhahit = kbZeroGlyph();
	let saraAa = kbZeroGlyph();
	if (script == KB_SCRIPT_THAI || script == KB_SCRIPT_LAO) {
		const thai = script == KB_SCRIPT_THAI;
		nikhahit = kbCodepointToGlyph(font, thai ? 0xE4D : 0xECD, 0, 0);
		saraAa = kbCodepointToGlyph(font, thai ? 0xE32 : 0xEB2, 0, 0);
	}
	const dottedCircle = kbCodepointToGlyph(font, 0x25CC, 0, 0);
	const whitespace = kbCodepointToGlyph(font, 0x20, 0, 0);

	const bake = bakeSequentialLookups(
		font,
		opList,
		features,
		shaper,
		choice.langsys,
		variationVector !== null,
		normalized,
		axisCount,
		murmur,
	);

	const config = new KbShapeConfig(font);
	config.script = script;
	config.language = language;
	config.langsys = choice.langsys;
	config.opList = opList;
	config.features = features;
	config.shaper = shaper;
	config.uid[0] = murmurFinalize(murmur);
	config.indicScriptProperties = indicScriptProperties;
	config.blwf = blwf;
	config.pref = pref;
	config.pstf = pstf;
	config.locl = locl;
	config.rphf = rphf;
	config.half = half;
	config.vatu = vatu;
	config.glyphCount = bake.glyphCount;
	config.lookupCount = bake.lookupCount;
	config.featureStageFirstLookupIndices = bake.featureStageFirstLookupIndices;
	config.sequentialLookups = bake.sequentialLookups;
	config.idSequentialLookupMatrix = bake.idSequentialLookupMatrix;
	config.virama = virama;
	config.dottedCircle = dottedCircle;
	config.whitespace = whitespace;
	config.nikhahit = nikhahit;
	config.saraAa = saraAa;
	return config;
}
