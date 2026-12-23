import { KbFeatureOverride, KbShapeConfig } from "../config";
import { kbPlaceGlyphConfig, kbPlaceShapeConfig } from "../shapeConfig";
import { KbContextFont, KbExistingShapeConfig, KbShapeContext } from "./state";

function sameVector(a: float32[], b: float32[]): boolean {
	if (a.length != b.length) {
		return false;
	}
	for (let i: int32 = 0; i < (a.length as int32); i++) {
		if (a[i] != b[i]) {
			return false;
		}
	}
	return true;
}

export function runFontEntry(ctx: KbShapeContext, fontPlusOne: int32): KbContextFont {
	if (fontPlusOne == 0) {
		throw new Error(
			"kb shape context: a run has no font; push one before shaping",
		);
	}
	return ctx.fonts[fontPlusOne - 1];
}

export function findOrCreateShapeConfig(
	ctx: KbShapeContext,
	fontPlusOne: int32,
	script: uint32,
	language: uint32,
): KbShapeConfig {
	const entry = runFontEntry(ctx, fontPlusOne);
	for (const existing of ctx.shapeConfigs) {
		if (
			existing.serial == entry.serial &&
			existing.script == script &&
			existing.language == language &&
			sameVector(existing.vector, entry.variationVector)
		) {
			return existing.config;
		}
	}
	const config = kbPlaceShapeConfig(
		entry.font,
		script,
		language,
		entry.variationVector,
		entry.serial as int64,
	);
	ctx.shapeConfigs.push(
		new KbExistingShapeConfig(
			entry.serial,
			entry.variationVector,
			script,
			language,
			config,
		),
	);
	return config;
}

export function findOrCreateGlyphConfig(
	ctx: KbShapeContext,
	config: KbShapeConfig,
	overrides: int32,
	count: int32,
): int32 {
	if (count <= 0) {
		return 0;
	}
	const list = ctx.hoisted[overrides];
	const uid = config.uid[0] ^ config.uid[1] ^ config.uid[2] ^ config.uid[3];
	for (const existing of ctx.glyphConfigs) {
		if (existing.uid != uid || (existing.overrides.length as int32) != count) {
			continue;
		}
		let same = true;
		for (let i: int32 = 0; i < count; i++) {
			if (
				existing.overrides[i].tag != list[i].tag ||
				existing.overrides[i].value != list[i].value
			) {
				same = false;
				break;
			}
		}
		if (same) {
			return existing.configPlusOne;
		}
	}
	const used: KbFeatureOverride[] = [];
	for (let i: int32 = 0; i < count; i++) {
		used.push(list[i]);
	}
	ctx.storage.configs.push(kbPlaceGlyphConfig(config, used));
	const configPlusOne = ctx.storage.configs.length as int32;
	ctx.glyphConfigs.push({ uid, overrides: used, configPlusOne });
	return configPlusOne;
}
