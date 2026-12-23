import { ColourGlyph, ColourTileBox, isSpriteFace } from "../face";
import {
	AtlasError,
	GlyphAtlas,
	GlyphTile,
	NO_GLYPH_PAGE,
	PageKind,
	acquire,
	quantizeX,
	release,
	snapBaseline,
	tile,
	transientRefusal,
} from "../glyphAtlas";
import { LaidGlyph, LineShapes, LineWrap, NO_GLYPH } from "../textLayout";
import { Transform2D } from "../types";
import { countRefusalReport, countRefusedGlyphs, glyphAtlas } from "./atlas";
import {
	colourBoxOf,
	colourPlacedGlyph,
	colourTileSize,
	mayDrawColour,
	outlineLaneFor,
	outlinePlacedGlyph,
	outlineWidthOf,
	placedGlyph,
	sdfOutlinePlacedGlyph,
	sdfPlacedGlyph,
} from "./glyphs";
import {
	LabelText,
	NOT_EMITTED,
	PlacedGlyph,
	PlacedLine,
	PlacementKey,
	TextRegime,
} from "./records";
import { labelTexts, releasePlacement } from "./table";

export function isPixelExact(world: Transform2D): boolean {
	return world.b == 0.0 && world.c == 0.0 && world.a == world.d && world.a > 0.0;
}

let sdfRegime: boolean = false;
const IDENTITY_NOISE: float32 = 0.00001;

export function setSdfRegime(on: boolean): void {
	when (voidSdfText) {
		sdfRegime = on;
	} else {
		if (on) {
			console.log("void2d: the SDF text regime was asked for without -d:voidSdfText");
			unreachable;
		}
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

function fraction(value: float32): float32 {
	return value - (Math.floor(value) as float32);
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

function sameKey(a: PlacementKey, b: PlacementKey): boolean {
	return a.a == b.a && a.b == b.b && a.c == b.c && a.d == b.d && a.scale == b.scale &&
		a.fracX == b.fracX && a.fracY == b.fracY && a.outline == b.outline;
}

// Early exits, not one struct compare: this runs for every label on every frame.
function placementCurrent(entry: LabelText, world: Transform2D, scale: float32): boolean {
	if (!entry.placedValid) { return false; }
	if (entry.key.outline != outlineWidthOf(entry)) { return false; }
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

let previousPlaced: Vec<PlacedGlyph> = [];
let previousLines: Vec<PlacedLine> = [];
const NOT_KEPT: int32 = -1;

function sameWriting(this entry: LabelText, li: int32): boolean {
	return entry.placedLines[li].stamp == entry.lineShapes.written[li].stamp;
}

function setPlacedLine(this entry: LabelText, li: int32, line: PlacedLine): void {
	if (li < (entry.placedLines.length as int32)) {
		entry.placedLines[li] = line;
	} else {
		entry.placedLines.push(line);
	}
}

// The glyphs placed past `keptEnd` replace [oldStart, oldEnd); the lines from `below` on keep theirs.
function moveIntoPlace(
	this entry: LabelText, oldStart: int32, oldEnd: int32, keptEnd: int32, below: int32,
): void {
	const added: int32 = (entry.placed.length as int32) - keptEnd;
	const moved: int32 = added - (oldEnd - oldStart);
	if (moved == 0) {
		for (let k: int32 = 0; k < added; k++) { entry.placed[oldStart + k] = entry.placed[keptEnd + k]; }
		entry.placed.shrink(keptEnd);
		return;
	}
	previousPlaced.length = 0;
	for (let k: int32 = keptEnd; k < keptEnd + added; k++) { previousPlaced.push(entry.placed[k]); }
	for (let k: int32 = oldEnd; k < keptEnd; k++) { previousPlaced.push(entry.placed[k]); }
	entry.placed.shrink(oldStart);
	for (const p of previousPlaced) { entry.placed.push(p); }
	for (let li: int32 = below; li < (entry.placedLines.length as int32); li++) {
		entry.placedLines[li].first = entry.placedLines[li].first + moved;
	}
}

export function placeLabel(index: int32, world: Transform2D, scale: float32): LabelText {
	const entry: LabelText = labelTexts[index];
	if (placementCurrent(entry, world, scale)) { return entry; }
	const regime: TextRegime = regimeOf(world);
	const pixelExact: boolean = regime == TextRegime.PixelExact;
	const linear: float32 = pixelExact
		? world.a
		: Math.sqrt(Math.abs(world.a * world.d - world.b * world.c)) as float32;
	const devicePerLocal: float32 = linear * scale;
	const fracX: float32 = fraction(world.tx * scale);
	const fracY: float32 = fraction(world.ty * scale);
	let refused: int32 = 0;
	let retryable: boolean = false;
	let refusal: string = "";
	const outlineWidth: float32 = outlineWidthOf(entry);
	let outlineLaneValue: int32 = 0;
	let outlineLaneChecked: boolean = false;
	let coverageInSdf: boolean = false;
	let colourGlyphs: int32 = 0;
	const bucketed: boolean = !translationOnly(world);
	const key: PlacementKey = placementKey(world, scale, regime, outlineWidth);
	const keeps: boolean = entry.refused == 0 && regime != TextRegime.Sdf && outlineWidth == 0.0 &&
		entry.regime == regime && sameKey(entry.key, key) && (entry.placedLines.length as int32) > 0;
	const shapes: LineShapes = entry.lineShapes;
	const atlas: GlyphAtlas = glyphAtlas;
	const lineCount: int32 = shapes.glyphStarts.length as int32;
	let from: int32 = 0;
	let until: int32 = lineCount;
	let oldStart: int32 = 0;
	let oldEnd: int32 = 0;
	let keptEnd: int32 = 0;
	let keepsBelow: boolean = false;
	if (keeps) {
		const held: int32 = entry.placedLines.length as int32;
		while (from < lineCount && from < held && entry.sameWriting(from)) {
			colourGlyphs = colourGlyphs + entry.placedLines[from].colour;
			from = from + 1;
		}
		if (held == lineCount) {
			while (until > from && entry.sameWriting(until - 1)) {
				until = until - 1;
				colourGlyphs = colourGlyphs + entry.placedLines[until].colour;
			}
		}
		keepsBelow = until < lineCount;
		const heldUntil: int32 = keepsBelow ? until : held;
		keptEnd = entry.placed.length as int32;
		oldStart = from < held ? entry.placedLines[from].first : keptEnd;
		oldEnd = heldUntil < held ? entry.placedLines[heldUntil].first : keptEnd;
		if (oldStart == 0 && !keepsBelow) {
			swap(previousPlaced, entry.placed);
		} else {
			previousPlaced.length = 0;
			for (let k: int32 = oldStart; k < oldEnd; k++) { previousPlaced.push(entry.placed[k]); }
		}
		previousLines.length = 0;
		for (let li: int32 = from; li < heldUntil; li++) { previousLines.push(entry.placedLines[li]); }
		if (!keepsBelow) {
			entry.placed.shrink(oldStart);
			entry.placedLines.shrink(from);
		}
		entry.placedValid = false;
	} else {
		releasePlacement(entry);
	}
	const ahead: int32 = keepsBelow ? keptEnd - oldStart : 0;
	if (devicePerLocal > 0.0 || regime == TextRegime.Sdf) {
		for (let li: int32 = from; li < until; li++) {
			const glyphStart: int32 = shapes.glyphStarts[li];
			const glyphEnd: int32 = li + 1 < lineCount
				? shapes.glyphStarts[li + 1]
				: entry.layout.glyphs.length as int32;
			const rowStart: int32 = shapes.rowStarts[li];
			const hasRow: boolean = rowStart < (entry.layout.lines.length as int32);
			const top: float32 = hasRow ? entry.layout.lines[rowStart].top : 0.0;
			const x: float32 = hasRow ? entry.layout.lines[rowStart].x : 0.0;
			const wrap: LineWrap = shapes.lines[li].wrap;
			const stamp: float64 = shapes.written[li].stamp;
			const first: int32 = (entry.placed.length as int32) - ahead;
			const colourBefore: int32 = colourGlyphs;
			const old: PlacedLine = keeps && li - from < (previousLines.length as int32)
				? previousLines[li - from]
				: {
					wrap: wrap, stamp: stamp, top: top, x: x, first: NOT_KEPT, count: 0, colour: 0,
					emitAt: NOT_EMITTED, emitCount: 0, emitPage: NO_GLYPH_PAGE,
				};
			if (old.first != NOT_KEPT && old.wrap === wrap && old.top == top && old.x == x) {
				let k: int32 = old.first - oldStart;
				for (let gi: int32 = glyphStart; gi < glyphEnd; gi++) {
					if (entry.layout.glyphs[gi].glyph == NO_GLYPH) { continue; }
					entry.placed.push({ ...previousPlaced[k], run: entry.layout.glyphs[gi].run });
					k = k + 1;
				}
				if (k != old.first - oldStart + old.count) {
					console.log(
						`void2d: a kept line placed ${old.count} glyphs and now draws ` +
						`${k - (old.first - oldStart)}`,
					);
					unreachable;
				}
				colourGlyphs = colourGlyphs + old.colour;
				previousLines[li - from].first = NOT_KEPT;
				entry.setPlacedLine(li, {
					wrap: wrap, stamp: stamp, top: top, x: x, first: first,
					count: (entry.placed.length as int32) - ahead - first,
					colour: colourGlyphs - colourBefore,
					emitAt: old.emitAt, emitCount: old.emitCount, emitPage: old.emitPage,
				});
				continue;
			}
			for (let gi: int32 = glyphStart; gi < glyphEnd; gi++) {
				const g: LaidGlyph = entry.layout.glyphs[gi];
				if (g.glyph == NO_GLYPH) { continue; }
				const baseline: float32 = entry.layout.lines[g.line].baseline;
				if (devicePerLocal > 0.0 && mayDrawColour(g.face)) {
					const sizePx: float32 = g.size * devicePerLocal;
					let tileSize: float32 = colourTileSize(sizePx, bucketed);
					let colourBox: ColourTileBox = colourBoxOf(g, tileSize);
					if (colourBox.glyph == ColourGlyph.Refused && tileSize != sizePx) {
						tileSize = sizePx;
						colourBox = colourBoxOf(g, tileSize);
					}
					if (colourBox.glyph == ColourGlyph.Refused) {
						refused = refused + 1;
						refusal = AtlasError.ColourRefused.toString();
						continue;
					}
					if (colourBox.glyph == ColourGlyph.Present) {
						let coloured = colourPlacedGlyph(
							g, colourBox, tileSize, sizePx, baseline, devicePerLocal, pixelExact, fracX, fracY,
						);
						if (!coloured.ok && coloured.error == AtlasError.TooLarge && tileSize != sizePx) {
							tileSize = sizePx;
							colourBox = colourBoxOf(g, tileSize);
							coloured = colourPlacedGlyph(
								g, colourBox, tileSize, sizePx, baseline, devicePerLocal, pixelExact, fracX,
								fracY,
							);
						}
						if (!coloured.ok) {
							refused = refused + 1;
							refusal = coloured.error.toString();
							retryable = retryable || transientRefusal(coloured.error);
							continue;
						}
						entry.placed.push(coloured.value);
						colourGlyphs = colourGlyphs + 1;
						coverageInSdf = coverageInSdf || regime == TextRegime.Sdf;
						continue;
					}
				}
				if (regime == TextRegime.Sdf) {
					const sdf = sdfPlacedGlyph(g, baseline);
					if (sdf.ok) {
						entry.placed.push(sdf.value);
						if (outlineWidth > 0.0) {
							const outlined = sdfOutlinePlacedGlyph(g, baseline, outlineWidth);
							if (!outlined.ok) {
								refused = refused + 1;
								refusal = outlined.error.toString();
								retryable = retryable || transientRefusal(outlined.error);
							} else if (outlined.value.w > 0.0) {
								entry.placedOutline.push(outlined.value);
							} else {
								atlas.release(outlined.value.tile);
							}
						}
						continue;
					}
					if (sdf.error != AtlasError.SdfCubicOutline || devicePerLocal <= 0.0) {
						refused = refused + 1;
						refusal = sdf.error.toString();
						retryable = retryable || transientRefusal(sdf.error);
						continue;
					}
					coverageInSdf = true;
				}
				let variant: int32 = 0;
				let whole: int32 = 0;
				let baselineDevice: int32 = 0;
				if (pixelExact) {
					const penDevice: float32 = fracX + (g.x + g.offsetX) * devicePerLocal;
					if (isSpriteFace(g.face)) {
						whole = snapBaseline(penDevice);
					} else {
						const q = quantizeX(penDevice);
						variant = q.variant;
						whole = q.whole;
					}
					baselineDevice = snapBaseline(fracY + (baseline + g.offsetY) * devicePerLocal);
				}
				const acquired = atlas.acquire({
					kind: PageKind.Coverage,
					face: g.face, glyph: g.glyph, sizePx: g.size * devicePerLocal, variant: variant,
					outline: 0,
				});
				if (!acquired.ok) {
					refused = refused + 1;
					refusal = acquired.error.toString();
					retryable = retryable || transientRefusal(acquired.error);
					continue;
				}
				const tileIndex: int32 = acquired.value;
				const t: GlyphTile = atlas.tile(tileIndex);
				entry.placed.push(placedGlyph(
					g, tileIndex, t, baseline, devicePerLocal, pixelExact, whole, baselineDevice,
				));
				if (outlineWidth > 0.0 && !outlineLaneChecked) {
					outlineLaneChecked = true;
					const lane = outlineLaneFor(outlineWidth, devicePerLocal, pixelExact);
					if (lane.ok) {
						outlineLaneValue = lane.value;
					} else {
						refused = refused + 1;
						refusal = lane.error.toString();
						retryable = retryable || transientRefusal(lane.error);
					}
				}
				if (outlineLaneValue > 0 && t.width > 0 && !isSpriteFace(g.face)) {
					const outlined = outlinePlacedGlyph(
						g, baseline, devicePerLocal, pixelExact, outlineLaneValue, variant, whole,
						baselineDevice,
					);
					if (!outlined.ok) {
						refused = refused + 1;
						refusal = outlined.error.toString();
						retryable = retryable || transientRefusal(outlined.error);
					} else if (outlined.value.w > 0.0) {
						entry.placedOutline.push(outlined.value);
					} else {
						atlas.release(outlined.value.tile);
					}
				}
			}
			entry.setPlacedLine(li, {
				wrap: wrap, stamp: stamp, top: top, x: x, first: first,
				count: (entry.placed.length as int32) - ahead - first, colour: colourGlyphs - colourBefore,
				emitAt: NOT_EMITTED, emitCount: 0, emitPage: NO_GLYPH_PAGE,
			});
		}
	}
	for (const old of previousLines) {
		if (old.first == NOT_KEPT) { continue; }
		for (let k: int32 = old.first - oldStart; k < old.first - oldStart + old.count; k++) {
			atlas.release(previousPlaced[k].tile);
		}
	}
	previousLines.length = 0;
	if (keepsBelow) { entry.moveIntoPlace(oldStart, oldEnd, keptEnd, until); }
	countRefusedGlyphs(refused);
	if (refused > 0 && refused != entry.refused) {
		countRefusalReport();
		console.log(
			`void2d: ${refused} of ${entry.layout.glyphs.length} glyphs of a label are not ` +
			`drawn, the glyph atlas refused them (${refusal})`,
		);
	}
	entry.refused = refused;
	entry.placedValid = refused == 0;
	entry.placementRetryable = retryable;
	entry.coverageInSdf = coverageInSdf;
	entry.colourGlyphs = colourGlyphs;
	entry.regime = regime;
	entry.key = key;
	return entry;
}
