import {
	COLOUR_RASTER_BAD_HANDLE,
	COLOUR_RASTER_OK,
	COLOUR_RASTER_OUTSIDE_PAGE,
	COLOUR_RASTER_REFUSED,
	COLOUR_RASTER_WRONG_PAGE_KIND,
	PAGE_RGBA,
	faceAt,
	state,
} from "../state";
import { void2dGlyphTileBox } from "../faces/boxes";
import { void2dGlyphFaceIsBrowserEmoji } from "../faces/lookup";
import { holdsBox, holdsKind, markDirtyBox, validPage } from "../pages/table";
import { platformFillColour } from "../platform";
import { needSlots } from "../spans";

when (voidColourEmoji) {
	import {
		void2dGlyphColourBox as tableBox,
		void2dGlyphColourRasterize as tableRasterize,
	} from "./tiles";
} else {
	import {
		void2dGlyphColourBox as tableBox,
		void2dGlyphColourRasterize as tableRasterize,
	} from "./absent";
}

const BOX_PRESENT: int32 = 1;

export function void2dGlyphColourBox(
	face: int32,
	glyph: int32,
	sizePx: float32,
	box: Span<int32>,
): void {
	if (!void2dGlyphFaceIsBrowserEmoji(face)) {
		tableBox(face, glyph, sizePx, box);
		return;
	}
	needSlots("void2dGlyphColourBox", box.length as int64, 6);
	box[0 .. 6].fill(0);
	void2dGlyphTileBox(face, glyph, sizePx, 0.0, box);
	if (box[2] > box[0] && box[3] > box[1]) {
		box[4] = BOX_PRESENT;
	}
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
	if (!void2dGlyphFaceIsBrowserEmoji(face)) {
		return tableRasterize(face, glyph, sizePx, page, x, y, w, h);
	}
	const platform = faceAt(face).platform;
	if (platform == null || !validPage(page) || w <= 0 || h <= 0) {
		return COLOUR_RASTER_BAD_HANDLE;
	}
	const p = state.pages[page];
	if (!p.holdsKind(PAGE_RGBA, "a", "colour")) {
		return COLOUR_RASTER_WRONG_PAGE_KIND;
	}
	if (!p.holdsBox("colour", x, y, w, h)) {
		return COLOUR_RASTER_OUTSIDE_PAGE;
	}
	let box: Vec<int32> = [0, 0, 0, 0];
	void2dGlyphTileBox(face, glyph, sizePx, 0.0, box);
	if (box[2] - box[0] != w || box[3] - box[1] != h) {
		return COLOUR_RASTER_REFUSED;
	}
	const texels = p.texels;
	platformFillColour(
		platform,
		glyph,
		sizePx,
		box[0],
		box[1],
		texels[(y * p.size + x) * 4 .. texels.length],
		w,
		h,
		p.size * 4,
	);
	markDirtyBox(p, x, y, w, h);
	return COLOUR_RASTER_OK;
}
