import { scaleForMappingEmToPixels } from "../../trueType";
import { GlyphBox } from "../../trueType/fontInfo";
import {
	getGlyphBitmapBoxSubpixel,
	makeGlyphBitmapSubpixel,
} from "../../trueType/rasterize";
import {
	COLOUR_ABSENT,
	COLOUR_MAX_LAYERS,
	COLOUR_MAX_TEXELS,
	COLOUR_REFUSED,
	ColourLayer,
	colourCompose,
	colourGlyphLayers,
} from "../../colourEmoji/colourFace";
import {
	COLOUR_RASTER_OK,
	COLOUR_RASTER_REFUSED,
	GlyphFace,
	fixed,
} from "../state";
import { colourOf } from "./faces";

export function layersOf(f: GlyphFace, glyph: int32, layers: ColourLayer[]): int32 {
	return colourGlyphLayers(
		colourOf(f),
		f.bytes.data,
		glyph,
		layers,
		COLOUR_MAX_LAYERS,
	);
}

export function newLayers(): ColourLayer[] {
	return new Array<ColourLayer>(COLOUR_MAX_LAYERS);
}

function layerInk(f: GlyphFace, glyph: int32, scale: float32): GlyphBox | null {
	const ink = getGlyphBitmapBoxSubpixel(f.info, glyph, scale, scale, 0.0, 0.0);
	return ink.x1 <= ink.x0 || ink.y1 <= ink.y0 ? null : ink;
}

function around(a: GlyphBox, b: GlyphBox): GlyphBox {
	return {
		x0: Math.min(a.x0, b.x0),
		y0: Math.min(a.y0, b.y0),
		x1: Math.max(a.x1, b.x1),
		y1: Math.max(a.y1, b.y1),
	};
}

// The box every layer's ink fits in, or the COLOUR_ status that says why there is none.
export function colourLayerBox(
	f: GlyphFace,
	glyph: int32,
	sizePx: float32,
): Result<GlyphBox, int32> {
	const layers = newLayers();
	const count = layersOf(f, glyph, layers);
	if (count < 0) {
		return Result.err(COLOUR_REFUSED);
	}
	const scale = scaleForMappingEmToPixels(f.info, sizePx);
	let box: GlyphBox | null = null;
	for (let i: int32 = 0; i < count; i++) {
		const ink = layerInk(f, layers[i].glyph, scale);
		if (ink != null) {
			box = box == null ? ink : around(box, ink);
		}
	}
	if (box == null) {
		return Result.err(COLOUR_ABSENT);
	}
	const w = box.x1 - box.x0;
	const h = box.y1 - box.y0;
	if ((w as int64) * (h as int64) > COLOUR_MAX_TEXELS) {
		console.error(
			`void2d: colour glyph ${glyph} is ${w}x${h} at ${fixed(sizePx, 1)} px, ` +
				`over the ${COLOUR_MAX_TEXELS} texel limit`,
		);
		return Result.err(COLOUR_REFUSED);
	}
	return Result.ok(box);
}

function drawLayer(
	f: GlyphFace,
	layer: ColourLayer,
	scale: float32,
	box: GlyphBox,
	tile: uint32[],
	w: int32,
	h: int32,
): void {
	const ink = layerInk(f, layer.glyph, scale);
	if (ink == null) {
		return;
	}
	const inkWidth = ink.x1 - ink.x0;
	const inkHeight = ink.y1 - ink.y0;
	const coverage: uint8[] = new Array<uint8>(inkWidth * inkHeight);
	makeGlyphBitmapSubpixel(
		f.info,
		coverage,
		inkWidth,
		inkHeight,
		inkWidth,
		scale,
		scale,
		0.0,
		0.0,
		layer.glyph,
	);
	colourCompose(
		tile,
		w,
		w,
		h,
		coverage,
		inkWidth,
		ink.x0 - box.x0,
		ink.y0 - box.y0,
		inkWidth,
		inkHeight,
		layer,
	);
}

export function colourLayerRasterize(
	f: GlyphFace,
	glyph: int32,
	sizePx: float32,
	tile: uint32[],
	w: int32,
	h: int32,
): int32 {
	const layered = colourLayerBox(f, glyph, sizePx);
	if (
		!layered.ok ||
		layered.value.x1 - layered.value.x0 != w ||
		layered.value.y1 - layered.value.y0 != h
	) {
		console.error(
			`void2d: colour tile ${w}x${h} does not match glyph ${glyph}'s layer box`,
		);
		return COLOUR_RASTER_REFUSED;
	}
	const layers = newLayers();
	const count = layersOf(f, glyph, layers);
	if (count < 0) {
		return COLOUR_RASTER_REFUSED;
	}
	tile.fill(0);
	const scale = scaleForMappingEmToPixels(f.info, sizePx);
	for (let i: int32 = 0; i < count; i++) {
		drawLayer(f, layers[i], scale, layered.value, tile, w, h);
	}
	return COLOUR_RASTER_OK;
}
