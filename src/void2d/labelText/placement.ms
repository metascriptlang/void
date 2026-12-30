import { GlyphAtlas } from "../glyphAtlas";
import { Transform2D } from "../types";
import { countRefusalReport, countRefusedGlyphs, glyphAtlas } from "./atlas";
import { Placing } from "./glyphs";
import { Replaced, placeLines, replaceAll, replaceChanged, settleLines } from "./lines";
import { LabelText, PlacementKey, TextRegime } from "./records";
import { labelTexts } from "./table";
import { stop } from "../stop";

export function isPixelExact(world: Transform2D): boolean {
	return world.b == 0.0 && world.c == 0.0 && world.a == world.d && world.a > 0.0;
}

let sdfRegime: boolean = false;
const IDENTITY_NOISE: float32 = 0.00001;

export function setSdfRegime(on: boolean): void {
	when (voidSdfText) {
		sdfRegime = on;
	} else {
		if (on) { stop("the SDF text regime was asked for without -d:voidSdfText"); }
	}
}

export function translationOnly(world: Transform2D): boolean {
	return Math.abs(world.a - 1.0) < IDENTITY_NOISE && Math.abs(world.d - 1.0) < IDENTITY_NOISE &&
		Math.abs(world.b) < IDENTITY_NOISE && Math.abs(world.c) < IDENTITY_NOISE;
}

export function regimeOf(world: Transform2D): TextRegime {
	when (voidSdfText) {
		if (sdfRegime) {
			return translationOnly(world) ? TextRegime.PixelExact : TextRegime.Sdf;
		}
	}
	return isPixelExact(world) ? TextRegime.PixelExact : TextRegime.Bitmap;
}

export function fraction(value: float32): float32 {
	return value - (Math.floor(value) as float32);
}

function outlineWidthOf(this entry: LabelText): float32 {
	when (voidTextOutline) {
		if (entry.outlineColor.a > 0.0 && entry.outlineWidth > 0.0) { return entry.outlineWidth; }
	}
	return 0.0;
}

function placementKey(
	world: Transform2D,
	scale: float32,
	regime: TextRegime,
	outline: float32,
): PlacementKey {
	const exact: boolean = regime == TextRegime.PixelExact;
	return {
		a: world.a,
		b: world.b,
		c: world.c,
		d: world.d,
		scale: scale,
		fracX: exact ? fraction(world.tx * scale) : 0.0,
		fracY: exact ? fraction(world.ty * scale) : 0.0,
		outline: outline,
	};
}

// Early exits, not one struct compare: this runs for every label on every frame.
function placementCurrent(this entry: LabelText, world: Transform2D, scale: float32): boolean {
	if (!entry.placedValid) { return false; }
	if (entry.key.outline != entry.outlineWidthOf()) { return false; }
	const regime: TextRegime = regimeOf(world);
	if (entry.regime != regime) { return false; }
	if (regime == TextRegime.Sdf && !entry.coverageInSdf) { return true; }
	if (entry.key.scale != scale) { return false; }
	if (entry.key.a != world.a || entry.key.b != world.b) { return false; }
	if (entry.key.c != world.c || entry.key.d != world.d) { return false; }
	if (regime != TextRegime.PixelExact) { return true; }
	return entry.key.fracX == fraction(world.tx * scale) &&
		entry.key.fracY == fraction(world.ty * scale);
}

function linesStand(this entry: LabelText, regime: TextRegime, key: PlacementKey): boolean {
	return entry.refused == 0 && regime != TextRegime.Sdf && key.outline == 0.0 &&
		entry.regime == regime && entry.key == key && (entry.placedLines.length as int32) > 0;
}

function placingOf(
	world: Transform2D,
	scale: float32,
	regime: TextRegime,
	outlineWidth: float32,
): Placing {
	const linear: float32 = regime == TextRegime.PixelExact
		? world.a
		: Math.sqrt(Math.abs(world.a * world.d - world.b * world.c)) as float32;
	return {
		regime: regime,
		devicePerLocal: linear * scale,
		fracX: fraction(world.tx * scale),
		fracY: fraction(world.ty * scale),
		bucketed: !translationOnly(world),
		outlineWidth: outlineWidth,
		outlineLane: null,
		refused: 0,
		refusal: null,
		retryable: false,
		coverageInSdf: false,
		colourGlyphs: 0,
	};
}

export function placeLabel(index: int32, world: Transform2D, scale: float32): LabelText {
	const entry: LabelText = labelTexts[index];
	if (entry.placementCurrent(world, scale)) { return entry; }
	const regime: TextRegime = regimeOf(world);
	const key: PlacementKey = placementKey(world, scale, regime, entry.outlineWidthOf());
	let placing: Placing = placingOf(world, scale, regime, key.outline);
	const replaced: Replaced = entry.linesStand(regime, key)
		? entry.replaceChanged(placing)
		: entry.replaceAll();
	const atlas: GlyphAtlas = glyphAtlas;
	if (placing.devicePerLocal > 0.0 || regime == TextRegime.Sdf) {
		entry.placeLines(atlas, replaced, placing);
	}
	entry.settleLines(atlas, replaced);
	entry.reportRefusals(placing);
	entry.refused = placing.refused;
	entry.placedValid = placing.refused == 0;
	entry.placementRetryable = placing.retryable;
	entry.coverageInSdf = placing.coverageInSdf;
	entry.colourGlyphs = placing.colourGlyphs;
	entry.regime = regime;
	entry.key = key;
	return entry;
}

function reportRefusals(this entry: LabelText, placing: Placing): void {
	countRefusedGlyphs(placing.refused);
	const refusal = placing.refusal;
	if (refusal === null || placing.refused == entry.refused) { return; }
	countRefusalReport();
	console.log(
		`void2d: ${placing.refused} of ${entry.layout.glyphs.length} glyphs of a label are not ` +
		`drawn, the glyph atlas refused them (${refusal.toString()})`,
	);
}
