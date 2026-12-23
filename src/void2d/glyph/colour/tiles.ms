import {
	COLOUR_ABSENT,
	COLOUR_NO_MEMORY,
	COLOUR_PRESENT,
	ColourBox,
	colourFaceHasLayers,
	colourGlyphBox,
	colourGlyphRender,
} from "../../colourEmoji/colourFace";
import {
	COLOUR_RASTER_BAD_HANDLE,
	COLOUR_RASTER_NO_MEMORY,
	COLOUR_RASTER_OK,
	COLOUR_RASTER_OUTSIDE_PAGE,
	COLOUR_RASTER_REFUSED,
	COLOUR_RASTER_WRONG_PAGE_KIND,
	PAGE_RGBA,
	faceAt,
	state,
} from "../state";
import { needSlots } from "../spans";
import { validFace } from "../faces/lookup";
import { pageKindName, tileOutside, validPage } from "../pages/table";
import { rgbaTexelAt, writeRgbaTile } from "../pages/texels";
import { colourOf } from "./faces";
import { colourLayerBox, colourLayerRasterize, layersOf, newLayers } from "./layers";

export function void2dGlyphColourBuilt(): int32 {
	return 1;
}

export function void2dGlyphColourFace(face: int32): int32 {
	return validFace(face) && state.faces[face].colourHandle >= 0 ? 1 : 0;
}

export function void2dGlyphColourBox(
	face: int32,
	glyph: int32,
	sizePx: float32,
	box: Span<int32>,
): void {
	needSlots("void2dGlyphColourBox", box.length as int64, 6);
	for (let i: int32 = 0; i < 6; i++) {
		box[i] = 0;
	}
	if (void2dGlyphColourFace(face) == 0) {
		return;
	}
	const f = faceAt(face);
	const found = new ColourBox();
	let status = colourGlyphBox(
		colourOf(f),
		f.bytes.data,
		glyph,
		sizePx,
		found,
	);
	if (status == COLOUR_PRESENT) {
		box[0] = found.bearingX;
		box[1] = -found.bearingY;
		box[2] = found.bearingX + found.width;
		box[3] = -found.bearingY + found.height;
		box[5] = found.ppem;
	} else if (
		status == COLOUR_ABSENT &&
		glyph > 0 &&
		sizePx > 0.0 &&
		colourFaceHasLayers(colourOf(f))
	) {
		const layered = colourLayerBox(f, glyph, sizePx);
		status = layered.status;
		if (status == COLOUR_PRESENT) {
			box[0] = layered.box.x0;
			box[1] = layered.box.y0;
			box[2] = layered.box.x1;
			box[3] = layered.box.y1;
		}
	}
	box[4] = status;
}

export function void2dGlyphColourLayerCount(
	face: int32,
	glyph: int32,
): int32 {
	if (void2dGlyphColourFace(face) == 0) {
		return 0;
	}
	return layersOf(state.faces[face], glyph, newLayers());
}

export function void2dGlyphColourLayerGlyph(
	face: int32,
	glyph: int32,
	index: int32,
): int32 {
	if (void2dGlyphColourFace(face) == 0) {
		return -1;
	}
	const layers = newLayers();
	const count = layersOf(state.faces[face], glyph, layers);
	return index >= 0 && index < count ? layers[index].glyph : -1;
}

export function void2dGlyphColourLayerRgba(
	face: int32,
	glyph: int32,
	index: int32,
): uint32 {
	if (void2dGlyphColourFace(face) == 0) {
		return 0;
	}
	const layers = newLayers();
	const count = layersOf(state.faces[face], glyph, layers);
	if (index < 0 || index >= count) {
		return 0;
	}
	const layer = layers[index];
	return (
		(layer.r as uint32) |
		((layer.g as uint32) << 8) |
		((layer.b as uint32) << 16) |
		((layer.a as uint32) << 24)
	);
}

export function void2dGlyphColourRasterize(
	face: int32,
	glyph: int32,
	sizePx: float32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	if (
		void2dGlyphColourFace(face) == 0 || !validPage(page) || w <= 0 || h <= 0
	) {
		return COLOUR_RASTER_BAD_HANDLE;
	}
	const p = state.pages[page];
	if (p.kind != PAGE_RGBA) {
		console.error(
			`void2d: a colour tile was aimed at a ${pageKindName(p.kind)} page`,
		);
		return COLOUR_RASTER_WRONG_PAGE_KIND;
	}
	if (tileOutside(p, x, y, w, h)) {
		console.error(
			`void2d: colour tile ${w}x${h} at (${x},${y}) falls outside its ${p.size} page`,
		);
		return COLOUR_RASTER_OUTSIDE_PAGE;
	}
	const f = faceAt(face);
	const tile: uint32[] = new Array<uint32>(w * h);
	for (let row: int32 = 0; row < h; row++) {
		for (let col: int32 = 0; col < w; col++) {
			tile[row * w + col] = rgbaTexelAt(p, x + col, y + row);
		}
	}
	const status = colourGlyphRender(
		colourOf(f),
		f.bytes.data,
		glyph,
		sizePx,
		tile,
		w,
		w,
		h,
	);
	if (status == COLOUR_ABSENT && colourFaceHasLayers(colourOf(f))) {
		const layered = colourLayerRasterize(f, glyph, sizePx, tile, w, h);
		if (layered != COLOUR_RASTER_OK) {
			return layered;
		}
	} else if (status == COLOUR_NO_MEMORY) {
		return COLOUR_RASTER_NO_MEMORY;
	} else if (status != COLOUR_PRESENT) {
		return COLOUR_RASTER_REFUSED;
	}
	writeRgbaTile(p, x, y, w, h, tile, w);
	return COLOUR_RASTER_OK;
}
