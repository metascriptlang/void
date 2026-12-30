import { isSpriteFace } from "../face";
import {
	AtlasError,
	GlyphAtlas,
	GlyphTile,
	PageKind,
	acquire,
	quantizeX,
	snapBaseline,
	tile,
	transientRefusal,
} from "../glyphAtlas";
import { LaidGlyph, NO_GLYPH } from "../textLayout";
import { LabelText, PlacedGlyph, TextRegime } from "./records";
import { baselineOn } from "./gridBaseline";

when (voidSdfText) {
	import { acquireSdf } from "../glyphAtlas";
	import { SDF_EM } from "../textSdf";
}

when (voidColourEmoji || emcc || js) {
	import { ColourGlyph, ColourTileBox, colourTileBox, drawsInColour } from "../face";
	import { acquireColour, colourBucket, colourKey } from "../glyphAtlas";
}

when (voidTextOutline) {
	import { COVERAGE_OUTLINE_PER_PX, acquireOutline, release } from "../glyphAtlas";
	import { deviceOutlineWidth, outlineLane } from "../textOutline";
}

when (voidSdfText && voidTextOutline) {
	import { SDF_OUTLINE_PER_TEXEL, acquireSdfOutline } from "../glyphAtlas";
}

export struct Placing {
	regime: TextRegime;
	devicePerLocal: float32;
	fracX: float32;
	fracY: float32;
	bucketed: boolean;
	outlineWidth: float32;
	outlineLane: int32 | null;
	refused: int32;
	refusal: AtlasError | null;
	retryable: boolean;
	coverageInSdf: boolean;
	colourGlyphs: int32;
}

struct DevicePen {
	whole: int32;
	variant: int32;
	baseline: int32;
}

export function uvRect(this t: GlyphTile): [float32, float32, float32, float32] {
	return [t.u0, t.v0, t.u1, t.v1];
}

export function placeGlyphs(
	this entry: LabelText,
	atlas: GlyphAtlas,
	from: int32,
	until: int32,
	ref placing: Placing,
): void {
	let line: int32 = -1;
	let baseline: float32 = 0.0;
	for (let gi: int32 = from; gi < until; gi++) {
		const g: LaidGlyph = entry.layout.glyphs[gi];
		if (g.glyph == NO_GLYPH) { continue; }
		if (g.line != line) {
			line = g.line;
			baseline = entry.baselineOn(
				entry.layout.lines[line], placing.regime, placing.fracY, placing.devicePerLocal,
			);
		}
		when (voidColourEmoji || emcc || js) {
			if (placing.devicePerLocal > 0.0 && drawsInColour(g.face) &&
				entry.placeColour(atlas, g, baseline, placing)) {
				continue;
			}
		}
		when (voidSdfText) {
			if (placing.regime == TextRegime.Sdf && entry.placeSdf(atlas, g, baseline, placing)) {
				continue;
			}
		}
		entry.placeCoverage(atlas, g, baseline, placing);
	}
}

function refuse(this ref placing: Placing, error: AtlasError): void {
	placing.refused = placing.refused + 1;
	placing.refusal = error;
	placing.retryable = placing.retryable || transientRefusal(error);
}

function placeCoverage(
	this entry: LabelText,
	atlas: GlyphAtlas,
	g: LaidGlyph,
	baseline: float32,
	ref placing: Placing,
): void {
	const pen: DevicePen = placing.penOf(g, baseline);
	const acquired = atlas.acquire({
		kind: PageKind.Coverage,
		face: g.face,
		glyph: g.glyph,
		sizePx: g.size * placing.devicePerLocal,
		variant: pen.variant,
		outline: 0,
	});
	if (!acquired.ok) {
		placing.refuse(acquired.error);
		return;
	}
	const t: GlyphTile = atlas.tile(acquired.value);
	entry.placed.push(placing.coverageQuad(g, acquired.value, t, baseline, pen));
	when (voidTextOutline) {
		if (placing.outlineWidth > 0.0) {
			entry.placeOutline(atlas, g, t.width > 0, baseline, pen, placing);
		}
	}
}

function penOf(this placing: Placing, g: LaidGlyph, baseline: float32): DevicePen {
	if (placing.regime != TextRegime.PixelExact) { return { whole: 0, variant: 0, baseline: 0 }; }
	const x: float32 = placing.fracX + (g.x + g.offsetX) * placing.devicePerLocal;
	const y: int32 = snapBaseline(
		placing.fracY + (baseline + g.offsetY) * placing.devicePerLocal,
	);
	if (isSpriteFace(g.face)) { return { whole: snapBaseline(x), variant: 0, baseline: y }; }
	const at = quantizeX(x);
	return { whole: at.whole, variant: at.variant, baseline: y };
}

function coverageQuad(
	this placing: Placing,
	g: LaidGlyph,
	tileIndex: int32,
	t: GlyphTile,
	baseline: float32,
	pen: DevicePen,
): PlacedGlyph {
	if (placing.regime != TextRegime.PixelExact) {
		return scaledQuad(g, tileIndex, t, baseline, placing.devicePerLocal);
	}
	const [u0, v0, u1, v1] = t.uvRect();
	return {
		tile: tileIndex,
		page: t.page,
		x: (pen.whole + t.left) as float32,
		y: (pen.baseline + t.top) as float32,
		w: t.width as float32,
		h: t.height as float32,
		u0: u0,
		v0: v0,
		u1: u1,
		v1: v1,
		run: g.run,
	};
}

function scaledQuad(
	g: LaidGlyph,
	tileIndex: int32,
	t: GlyphTile,
	baseline: float32,
	texelsPerLocal: float32,
): PlacedGlyph {
	const [u0, v0, u1, v1] = t.uvRect();
	return {
		tile: tileIndex,
		page: t.page,
		x: g.x + g.offsetX + (t.left as float32) / texelsPerLocal,
		y: baseline + g.offsetY + (t.top as float32) / texelsPerLocal,
		w: (t.width as float32) / texelsPerLocal,
		h: (t.height as float32) / texelsPerLocal,
		u0: u0,
		v0: v0,
		u1: u1,
		v1: v1,
		run: g.run,
	};
}

when (voidSdfText || voidColourEmoji || emcc || js) {
	function stretchedQuad(
		run: int32,
		tileIndex: int32,
		t: GlyphTile,
		x: float32,
		y: float32,
		perTexel: float32,
	): PlacedGlyph {
		const [u0, v0, u1, v1] = t.uvRect();
		return {
			tile: tileIndex,
			page: t.page,
			x: x + (t.left as float32) * perTexel,
			y: y + (t.top as float32) * perTexel,
			w: (t.width as float32) * perTexel,
			h: (t.height as float32) * perTexel,
			u0: u0,
			v0: v0,
			u1: u1,
			v1: v1,
			run: run,
		};
	}
}

when (voidTextOutline) {
	function coverageLane(this ref placing: Placing): int32 {
		const measured = placing.outlineLane;
		if (measured !== null) { return measured; }
		const width: float32 = deviceOutlineWidth(
			placing.outlineWidth,
			placing.devicePerLocal,
			placing.regime == TextRegime.PixelExact,
		);
		let lane: int32 = 0;
		const fitted = outlineLane(width, COVERAGE_OUTLINE_PER_PX);
		if (fitted.ok) { lane = fitted.value; } else { placing.refuse(fitted.error); }
		placing.outlineLane = lane;
		return lane;
	}

	function placeOutline(
		this entry: LabelText,
		atlas: GlyphAtlas,
		g: LaidGlyph,
		inked: boolean,
		baseline: float32,
		pen: DevicePen,
		ref placing: Placing,
	): void {
		const lane: int32 = placing.coverageLane();
		if (lane < 1 || !inked || isSpriteFace(g.face)) { return; }
		const acquired = atlas.acquireOutline({
			kind: PageKind.Coverage,
			face: g.face,
			glyph: g.glyph,
			sizePx: g.size * placing.devicePerLocal,
			variant: pen.variant,
			outline: lane,
		});
		if (!acquired.ok) {
			placing.refuse(acquired.error);
			return;
		}
		const t: GlyphTile = atlas.tile(acquired.value);
		entry.keepOutline(atlas, placing.coverageQuad(g, acquired.value, t, baseline, pen));
	}

	function keepOutline(this entry: LabelText, atlas: GlyphAtlas, quad: PlacedGlyph): void {
		if (quad.w > 0.0) {
			entry.placedOutline.push(quad);
		} else {
			atlas.release(quad.tile);
		}
	}
}

when (voidSdfText) {
	function placeSdf(
		this entry: LabelText,
		atlas: GlyphAtlas,
		g: LaidGlyph,
		baseline: float32,
		ref placing: Placing,
	): boolean {
		const acquired = atlas.acquireSdf(g.face, g.glyph);
		if (!acquired.ok) {
			if (acquired.error != AtlasError.SdfCubicOutline || placing.devicePerLocal <= 0.0) {
				placing.refuse(acquired.error);
				return true;
			}
			placing.coverageInSdf = true;
			return false;
		}
		entry.placed.push(sdfQuad(atlas, g, acquired.value, baseline));
		when (voidTextOutline) {
			if (placing.outlineWidth > 0.0) {
				const outlined = sdfOutlineTile(atlas, g, placing.outlineWidth);
				if (outlined.ok) {
					entry.keepOutline(atlas, sdfQuad(atlas, g, outlined.value, baseline));
				} else {
					placing.refuse(outlined.error);
				}
			}
		}
		return true;
	}

	function sdfQuad(
		atlas: GlyphAtlas,
		g: LaidGlyph,
		tileIndex: int32,
		baseline: float32,
	): PlacedGlyph {
		const t: GlyphTile = atlas.tile(tileIndex);
		return stretchedQuad(
			g.run, tileIndex, t, g.x + g.offsetX, baseline + g.offsetY, g.size / SDF_EM,
		);
	}
}

when (voidSdfText && voidTextOutline) {
	function sdfOutlineTile(
		atlas: GlyphAtlas,
		g: LaidGlyph,
		widthLocal: float32,
	): Result<int32, AtlasError> {
		const lane: int32 = try outlineLane(widthLocal * SDF_EM / g.size, SDF_OUTLINE_PER_TEXEL);
		return atlas.acquireSdfOutline(g.face, g.glyph, lane);
	}
}

when (voidColourEmoji || emcc || js) {
	function placeColour(
		this entry: LabelText,
		atlas: GlyphAtlas,
		g: LaidGlyph,
		baseline: float32,
		ref placing: Placing,
	): boolean {
		const sizePx: float32 = g.size * placing.devicePerLocal;
		let tileSize: float32 = placing.bucketed ? colourBucket(sizePx) : sizePx;
		let box: ColourTileBox = colourTileBox(g.face, g.glyph, tileSize);
		if (box.glyph == ColourGlyph.Refused && tileSize != sizePx) {
			tileSize = sizePx;
			box = colourTileBox(g.face, g.glyph, sizePx);
		}
		if (box.glyph == ColourGlyph.Absent) { return false; }
		if (box.glyph == ColourGlyph.Refused) {
			placing.refuse(AtlasError.ColourRefused);
			return true;
		}
		let acquired = colourTile(atlas, g, box, tileSize);
		if (!acquired.ok && acquired.error == AtlasError.TooLarge && tileSize != sizePx) {
			tileSize = sizePx;
			box = colourTileBox(g.face, g.glyph, sizePx);
			acquired = colourTile(atlas, g, box, sizePx);
		}
		if (!acquired.ok) {
			placing.refuse(acquired.error);
			return true;
		}
		const t: GlyphTile = atlas.tile(acquired.value);
		entry.placed.push(placing.colourQuad(g, acquired.value, t, baseline, tileSize));
		placing.colourGlyphs = placing.colourGlyphs + 1;
		placing.coverageInSdf = placing.coverageInSdf || placing.regime == TextRegime.Sdf;
		return true;
	}

	function colourTile(
		atlas: GlyphAtlas,
		g: LaidGlyph,
		box: ColourTileBox,
		tileSize: float32,
	): Result<int32, AtlasError> {
		return atlas.acquireColour(
			colourKey(g.face, g.glyph, tileSize),
			box.right - box.left,
			box.bottom - box.top,
			box.left,
			box.top,
		);
	}

	function colourQuad(
		this placing: Placing,
		g: LaidGlyph,
		tileIndex: int32,
		t: GlyphTile,
		baseline: float32,
		tileSize: float32,
	): PlacedGlyph {
		if (placing.regime != TextRegime.PixelExact) {
			return scaledQuad(g, tileIndex, t, baseline, tileSize / g.size);
		}
		const sizePx: float32 = g.size * placing.devicePerLocal;
		const x: int32 = snapBaseline(
			placing.fracX + (g.x + g.offsetX) * placing.devicePerLocal,
		);
		const y: int32 = snapBaseline(
			placing.fracY + (baseline + g.offsetY) * placing.devicePerLocal,
		);
		return stretchedQuad(
			g.run, tileIndex, t, x as float32, y as float32, sizePx / tileSize,
		);
	}
}
