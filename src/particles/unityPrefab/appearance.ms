import {
	ColorBySpeedModule, ColorOverLifetimeModule, NoiseModule, NoiseQuality, RotationBySpeedModule,
	RotationOverLifetimeModule, SizeBySpeedModule, SizeOverLifetimeModule,
	TextureSheetAnimationModule, TextureSheetAnimationType, TextureSheetMode, TextureSheetRowMode,
	TextureSheetTimeMode,
} from "../asset";
import { PrefabError } from "./error";
import { Place } from "./place";
import { curve, gradient } from "./curves";

export function readColor(m: Place, ref color: ColorOverLifetimeModule): Result<void, PrefabError> {
	color.enabled = try m.flag("enabled");
	color.color = try m.gradient("gradient");
	return Result.ok(null);
}

export function readColorBySpeed(
	m: Place, ref color: ColorBySpeedModule,
): Result<void, PrefabError> {
	color.enabled = try m.flag("enabled");
	color.color = try m.gradient("gradient");
	color.range = try m.range("range");
	return Result.ok(null);
}

export function readSize(m: Place, ref size: SizeOverLifetimeModule): Result<void, PrefabError> {
	size.enabled = try m.flag("enabled");
	size.separateAxes = try m.flag("separateAxes");
	size.x = try m.curve("curve");
	size.y = try m.curve("y");
	size.z = try m.curve("z");
	return Result.ok(null);
}

export function readSizeBySpeed(m: Place, ref size: SizeBySpeedModule): Result<void, PrefabError> {
	size.enabled = try m.flag("enabled");
	size.separateAxes = try m.flag("separateAxes");
	size.x = try m.curve("curve");
	size.y = try m.curve("y");
	size.z = try m.curve("z");
	size.range = try m.range("range");
	return Result.ok(null);
}

// Radians per second in the file and in the asset.
export function readRotation(
	m: Place, ref rotation: RotationOverLifetimeModule,
): Result<void, PrefabError> {
	rotation.enabled = try m.flag("enabled");
	rotation.separateAxes = try m.flag("separateAxes");
	rotation.x = try m.curve("x");
	rotation.y = try m.curve("y");
	rotation.z = try m.curve("curve");
	return Result.ok(null);
}

export function readRotationBySpeed(
	m: Place, ref rotation: RotationBySpeedModule,
): Result<void, PrefabError> {
	rotation.enabled = try m.flag("enabled");
	rotation.separateAxes = try m.flag("separateAxes");
	rotation.x = try m.curve("x");
	rotation.y = try m.curve("y");
	rotation.z = try m.curve("curve");
	rotation.range = try m.range("range");
	return Result.ok(null);
}

export function readNoise(m: Place, ref noise: NoiseModule): Result<void, PrefabError> {
	noise.enabled = try m.flag("enabled");
	noise.separateAxes = try m.flag("separateAxes");
	noise.strengthX = try m.curve("strength");
	noise.strengthY = try m.curve("strengthY");
	noise.strengthZ = try m.curve("strengthZ");
	noise.frequency = try m.number("frequency");
	noise.scrollSpeed = try m.curve("scrollSpeed");
	noise.damping = try m.flag("damping");
	noise.octaveCount = try m.integer("octaves");
	noise.octaveMultiplier = try m.number("octaveMultiplier");
	noise.octaveScale = try m.number("octaveScale");
	noise.quality = (try m.oneOf("quality", 3)) as NoiseQuality;
	noise.remapEnabled = try m.flag("remapEnabled");
	noise.remapX = try m.curve("remap");
	noise.remapY = try m.curve("remapY");
	noise.remapZ = try m.curve("remapZ");
	noise.positionAmount = try m.curve("positionAmount");
	noise.rotationAmount = try m.curve("rotationAmount");
	noise.sizeAmount = try m.curve("sizeAmount");
	return Result.ok(null);
}

export function readTextureSheet(
	m: Place, ref sheet: TextureSheetAnimationModule,
): Result<void, PrefabError> {
	sheet.enabled = try m.flag("enabled");
	sheet.mode = (try m.oneOf("mode", 2)) as TextureSheetMode;
	sheet.numTilesX = try m.integer("tilesX");
	sheet.numTilesY = try m.integer("tilesY");
	sheet.animation = (try m.oneOf("animationType", 2)) as TextureSheetAnimationType;
	const rowMode: int32 = try m.oneOf("rowMode", 3);
	if (rowMode == 2) { return Result.err(m.unsupported("rowMode", "mesh index rows")); }
	sheet.rowMode = rowMode == 1 ? TextureSheetRowMode.Random : TextureSheetRowMode.Custom;
	sheet.rowIndex = try m.integer("rowIndex");
	sheet.timeMode = (try m.oneOf("timeMode", 3)) as TextureSheetTimeMode;
	sheet.frameOverTime = try m.curve("frameOverTime");
	sheet.startFrame = try m.curve("startFrame");
	sheet.fps = try m.number("fps");
	sheet.speedRange = try m.range("speedRange");
	sheet.cycleCount = try m.integer("cycles");
	sheet.flipU = try m.number("flipU");
	sheet.flipV = try m.number("flipV");
	const sprites: Vec<Place> = try m.items("sprites");
	sheet.spriteCount = sprites.length as int32;
	return Result.ok(null);
}
