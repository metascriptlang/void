import {
	ColourGlyph,
	ColourTileBox,
	colourTileBox,
	hasColourTables,
} from "../face";
import {
	AtlasError,
	GLYPH_PAGE_SIZE,
	GlyphTile,
	PageKind,
	snapBaseline,
	tile,
} from "../glyphAtlas";
import { LaidGlyph } from "../textLayout";
import { glyphAtlas } from "./atlas";
import { LabelText, PlacedGlyph } from "./records";

when (voidSdfText) {
	import { acquireSdf } from "../glyphAtlas";
	import { SDF_EM } from "../textSdf";
}

when (voidColourEmoji) {
	import { acquireColour, colourBucket, colourKey } from "../glyphAtlas";
}

when (voidTextOutline) {
	import { acquireOutline, COVERAGE_OUTLINE_PER_PX } from "../glyphAtlas";
	import { outlineLane, deviceOutlineWidth } from "../textOutline";
}

when (voidSdfText && voidTextOutline) {
	import { acquireSdfOutline, SDF_OUTLINE_PER_TEXEL } from "../glyphAtlas";
}

export function uvRect(this t: GlyphTile): [float32, float32, float32, float32] {
	const size: float32 = GLYPH_PAGE_SIZE as float32;
	return [
		(t.x as float32) / size,
		(t.y as float32) / size,
		((t.x + t.width) as float32) / size,
		((t.y + t.height) as float32) / size,
	];
}

export function placedGlyph(
	g: LaidGlyph,
	tileIndex: int32,
	t: GlyphTile,
	baseline: float32,
	devicePerLocal: float32,
	pixelExact: boolean,
	whole: int32,
	baselineDevice: int32,
): PlacedGlyph {
	const [u0, v0, u1, v1] = t.uvRect();
	const w: float32 = t.width as float32;
	const h: float32 = t.height as float32;
	if (pixelExact) {
		return {
			tile: tileIndex, page: t.page,
			x: (whole + t.left) as float32, y: (baselineDevice + t.top) as float32,
			w: w, h: h, u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		};
	}
	return {
		tile: tileIndex, page: t.page,
		x: g.x + g.offsetX + (t.left as float32) / devicePerLocal,
		y: baseline + g.offsetY + (t.top as float32) / devicePerLocal,
		w: w / devicePerLocal, h: h / devicePerLocal,
		u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
	};
}

when (voidSdfText) {
	export function sdfPlacedGlyph(g: LaidGlyph, baseline: float32): Result<PlacedGlyph, AtlasError> {
		const acquired = glyphAtlas.acquireSdf(g.face, g.glyph);
		if (!acquired.ok) { return Result.err(acquired.error); }
		const t: GlyphTile = glyphAtlas.tile(acquired.value);
		const [u0, v0, u1, v1] = t.uvRect();
		const k: float32 = g.size / SDF_EM;
		return Result.ok({
			tile: acquired.value, page: t.page,
			x: g.x + g.offsetX + (t.left as float32) * k,
			y: baseline + g.offsetY + (t.top as float32) * k,
			w: (t.width as float32) * k, h: (t.height as float32) * k,
			u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		});
	}
} else {
	export function sdfPlacedGlyph(g: LaidGlyph, baseline: float32): Result<PlacedGlyph, AtlasError> {
		console.log("void2d: a label chose the SDF text regime in a build without -d:voidSdfText");
		unreachable;
	}
}

when (voidTextOutline) {
	export function outlineWidthOf(entry: LabelText): float32 {
		return entry.outlineColor.a > 0.0 && entry.outlineWidth > 0.0 ? entry.outlineWidth : 0.0;
	}

	export function outlineLaneFor(
		widthLocal: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
	): Result<int32, AtlasError> {
		return outlineLane(
			deviceOutlineWidth(widthLocal, devicePerLocal, pixelExact), COVERAGE_OUTLINE_PER_PX,
		);
	}

	export function outlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		lane: int32,
		variant: int32,
		whole: int32,
		baselineDevice: int32,
	): Result<PlacedGlyph, AtlasError> {
		const acquired = glyphAtlas.acquireOutline({
			kind: PageKind.Coverage,
			face: g.face, glyph: g.glyph, sizePx: g.size * devicePerLocal, variant: variant,
			outline: lane,
		});
		if (!acquired.ok) { return Result.err(acquired.error); }
		return Result.ok(placedGlyph(
			g, acquired.value, glyphAtlas.tile(acquired.value), baseline, devicePerLocal,
			pixelExact, whole, baselineDevice,
		));
	}
} else {
	export function outlineWidthOf(entry: LabelText): float32 {
		return 0.0;
	}

	export function outlineLaneFor(
		widthLocal: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
	): Result<int32, AtlasError> {
		return Result.ok(0);
	}

	export function outlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		lane: int32,
		variant: int32,
		whole: int32,
		baselineDevice: int32,
	): Result<PlacedGlyph, AtlasError> {
		console.log(
			"void2d text outline: a label placed an outline in a build without -d:voidTextOutline",
		);
		unreachable;
	}
}

when (voidSdfText && voidTextOutline) {
	export function sdfOutlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		widthLocal: float32,
	): Result<PlacedGlyph, AtlasError> {
		const lane = outlineLane(widthLocal * SDF_EM / g.size, SDF_OUTLINE_PER_TEXEL);
		if (!lane.ok) { return Result.err(lane.error); }
		const acquired = glyphAtlas.acquireSdfOutline(g.face, g.glyph, lane.value);
		if (!acquired.ok) { return Result.err(acquired.error); }
		const t: GlyphTile = glyphAtlas.tile(acquired.value);
		const [u0, v0, u1, v1] = t.uvRect();
		const k: float32 = g.size / SDF_EM;
		return Result.ok({
			tile: acquired.value, page: t.page,
			x: g.x + g.offsetX + (t.left as float32) * k,
			y: baseline + g.offsetY + (t.top as float32) * k,
			w: (t.width as float32) * k, h: (t.height as float32) * k,
			u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		});
	}
} else {
	export function sdfOutlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		widthLocal: float32,
	): Result<PlacedGlyph, AtlasError> {
		console.log(
			"void2d text outline: a label chose the SDF outline without SDF text and outline both",
		);
		unreachable;
	}
}

when (voidColourEmoji) {
	export function mayDrawColour(face: int32): boolean {
		return hasColourTables(face);
	}

	export function colourTileSize(sizePx: float32, bucketed: boolean): float32 {
		return bucketed ? colourBucket(sizePx) : sizePx;
	}

	export function colourBoxOf(g: LaidGlyph, tileSize: float32): ColourTileBox {
		return colourTileBox(g.face, g.glyph, tileSize);
	}

	export function colourPlacedGlyph(
		g: LaidGlyph,
		box: ColourTileBox,
		tileSize: float32,
		sizePx: float32,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		fracX: float32,
		fracY: float32,
	): Result<PlacedGlyph, AtlasError> {
		const acquired = glyphAtlas.acquireColour(
			colourKey(g.face, g.glyph, tileSize),
			box.right - box.left, box.bottom - box.top, box.left, box.top,
		);
		if (!acquired.ok) { return Result.err(acquired.error); }
		const t: GlyphTile = glyphAtlas.tile(acquired.value);
		if (!pixelExact) {
			return Result.ok(placedGlyph(
				g, acquired.value, t, baseline, tileSize / g.size, false, 0, 0,
			));
		}
		const k: float32 = sizePx / tileSize;
		const [u0, v0, u1, v1] = t.uvRect();
		return Result.ok({
			tile: acquired.value, page: t.page,
			x: (snapBaseline(fracX + (g.x + g.offsetX) * devicePerLocal) as float32) +
				(t.left as float32) * k,
			y: (snapBaseline(fracY + (baseline + g.offsetY) * devicePerLocal) as float32) +
				(t.top as float32) * k,
			w: (t.width as float32) * k, h: (t.height as float32) * k,
			u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		});
	}
} else {
	export function mayDrawColour(face: int32): boolean {
		return false;
	}

	export function colourTileSize(sizePx: float32, bucketed: boolean): float32 {
		return sizePx;
	}

	export function colourBoxOf(g: LaidGlyph, tileSize: float32): ColourTileBox {
		return { left: 0, top: 0, right: 0, bottom: 0, glyph: ColourGlyph.Absent, ppem: 0 };
	}

	export function colourPlacedGlyph(
		g: LaidGlyph,
		box: ColourTileBox,
		tileSize: float32,
		sizePx: float32,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		fracX: float32,
		fracY: float32,
	): Result<PlacedGlyph, AtlasError> {
		console.log("void2d: a label placed a colour glyph in a build without -d:voidColourEmoji");
		unreachable;
	}
}
