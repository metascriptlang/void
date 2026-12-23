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
	COLOUR_PRESENT,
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

export struct LayerBox {
	status: int32;
	box: GlyphBox;
}

export function colourLayerBox(
	f: GlyphFace,
	glyph: int32,
	sizePx: float32,
): LayerBox {
	const layers = newLayers();
	const count = layersOf(f, glyph, layers);
	const none: GlyphBox = { x0: 0, y0: 0, x1: 0, y1: 0 };
	if (count < 0) {
		return { status: COLOUR_REFUSED, box: none };
	}
	const scale = scaleForMappingEmToPixels(f.info, sizePx);
	let box: GlyphBox = none;
	let inked: boolean = false;
	for (let i: int32 = 0; i < count; i++) {
		const ink = getGlyphBitmapBoxSubpixel(
			f.info,
			layers[i].glyph,
			scale,
			scale,
			0.0,
			0.0,
		);
		if (ink.x1 <= ink.x0 || ink.y1 <= ink.y0) {
			continue;
		}
		if (!inked || ink.x0 < box.x0) {
			box.x0 = ink.x0;
		}
		if (!inked || ink.y0 < box.y0) {
			box.y0 = ink.y0;
		}
		if (!inked || ink.x1 > box.x1) {
			box.x1 = ink.x1;
		}
		if (!inked || ink.y1 > box.y1) {
			box.y1 = ink.y1;
		}
		inked = true;
	}
	if (!inked) {
		return { status: COLOUR_ABSENT, box: box };
	}
	if (
		((box.x1 - box.x0) as int64) * ((box.y1 - box.y0) as int64) >
		COLOUR_MAX_TEXELS
	) {
		console.error(
			`void2d: colour glyph ${glyph} is ${box.x1 - box.x0}x${box.y1 - box.y0} at ${fixed(sizePx, 1)} px, over the ${COLOUR_MAX_TEXELS} texel limit`,
		);
		return { status: COLOUR_REFUSED, box: box };
	}
	return { status: COLOUR_PRESENT, box: box };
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
	const box = layered.box;
	if (
		layered.status != COLOUR_PRESENT ||
		box.x1 - box.x0 != w ||
		box.y1 - box.y0 != h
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
	for (let i: int32 = 0; i < w * h; i++) {
		tile[i] = 0;
	}
	const scale = scaleForMappingEmToPixels(f.info, sizePx);
	for (let i: int32 = 0; i < count; i++) {
		const ink = getGlyphBitmapBoxSubpixel(
			f.info,
			layers[i].glyph,
			scale,
			scale,
			0.0,
			0.0,
		);
		const inkWidth = ink.x1 - ink.x0;
		const inkHeight = ink.y1 - ink.y0;
		if (inkWidth <= 0 || inkHeight <= 0) {
			continue;
		}
		const coverage: uint8[] = new Array<uint8>(inkWidth * inkHeight);
		for (let texel: int32 = 0; texel < inkWidth * inkHeight; texel++) {
			coverage[texel] = 0;
		}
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
			layers[i].glyph,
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
			layers[i],
		);
	}
	return COLOUR_RASTER_OK;
}
