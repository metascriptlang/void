import { COLOUR_RASTER_REFUSED } from "../state";
import { needSlots } from "../spans";

export function void2dGlyphColourBuilt(): int32 {
	return 0;
}

export function void2dGlyphColourFace(face: int32): int32 {
	return 0;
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
	console.error(
		"void2d: a colour tile was asked for but -d:voidColourEmoji is not built",
	);
	return COLOUR_RASTER_REFUSED;
}

export function void2dGlyphColourLayerCount(
	face: int32,
	glyph: int32,
): int32 {
	return 0;
}

export function void2dGlyphColourLayerGlyph(
	face: int32,
	glyph: int32,
	index: int32,
): int32 {
	return -1;
}

export function void2dGlyphColourLayerRgba(
	face: int32,
	glyph: int32,
	index: int32,
): uint32 {
	return 0;
}
