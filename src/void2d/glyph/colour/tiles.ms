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
import { needSlots, putBox } from "../spans";
import { validFace } from "../faces/lookup";
import { holdsBox, holdsKind, validPage } from "../pages/table";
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
	box[0 .. 6].fill(0);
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
		if (layered.ok) {
			putBox(box, layered.value);
			status = COLOUR_PRESENT;
		} else {
			status = layered.error;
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
	if (!p.holdsKind(PAGE_RGBA, "a", "colour")) {
		return COLOUR_RASTER_WRONG_PAGE_KIND;
	}
	if (!p.holdsBox("colour", x, y, w, h)) {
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
