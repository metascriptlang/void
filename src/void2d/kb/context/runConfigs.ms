import { KbFeatureOverride, KbShapeConfig } from "../config";
import { kbPlaceGlyphConfig, kbPlaceShapeConfig } from "../shapeConfig";
import {
	KbContextFont,
	KbExistingShapeConfig,
	KbRunAttributes,
	KbShapeContext,
} from "./state";

function sameVector(a: float32[], b: float32[]): boolean {
	if (a.length != b.length) {
		return false;
	}
	for (let i: int32 = 0; i < a.length; i++) {
		if (a[i] != b[i]) {
			return false;
		}
	}
	return true;
}

export function runFontEntry(ctx: KbShapeContext, fontPlusOne: int32): KbContextFont {
	if (fontPlusOne == 0) {
		throw new Error("kb shape context: a run has no font; push one before shaping");
	}
	return ctx.fonts[fontPlusOne - 1];
}

export function findOrCreateShapeConfig(
	ctx: KbShapeContext,
	run: Readonly<KbRunAttributes>,
): KbShapeConfig {
	const entry = runFontEntry(ctx, run.fontPlusOne);
	for (const existing of ctx.shapeConfigs) {
		if (
			existing.serial == entry.serial &&
			existing.script == run.script &&
			existing.language == ctx.language &&
			sameVector(existing.vector, entry.variationVector)
		) {
			return existing.config;
		}
	}
	const config = kbPlaceShapeConfig(
		entry.font,
		run.script,
		ctx.language,
		entry.variationVector,
		entry.serial as int64,
	);
	ctx.shapeConfigs.push(
		new KbExistingShapeConfig(
			entry.serial,
			entry.variationVector,
			run.script,
			ctx.language,
			config,
		),
	);
	return config;
}

function sameOverrides(a: KbFeatureOverride[], b: KbFeatureOverride[]): boolean {
	if (a.length != b.length) {
		return false;
	}
	for (let i: int32 = 0; i < a.length; i++) {
		if (a[i].tag != b[i].tag || a[i].value != b[i].value) {
			return false;
		}
	}
	return true;
}

export function findOrCreateGlyphConfig(
	ctx: KbShapeContext,
	config: KbShapeConfig,
	overrides: KbFeatureOverride[],
): int32 {
	const uid = config.uid[0] ^ config.uid[1] ^ config.uid[2] ^ config.uid[3];
	for (const existing of ctx.glyphConfigs) {
		if (existing.uid == uid && sameOverrides(existing.overrides, overrides)) {
			return existing.configPlusOne;
		}
	}
	ctx.storage.configs.push(kbPlaceGlyphConfig(config, overrides));
	const configPlusOne = ctx.storage.configs.length as int32;
	ctx.glyphConfigs.push({ uid, overrides, configPlusOne });
	return configPlusOne;
}
