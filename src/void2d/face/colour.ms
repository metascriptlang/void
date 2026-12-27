import {
	void2dGlyphColourBox,
	void2dGlyphColourBuilt,
	void2dGlyphColourFace,
	void2dGlyphColourLayerCount,
	void2dGlyphColourLayerGlyph,
	void2dGlyphColourLayerRgba,
	void2dGlyphColourOnly,
	void2dGlyphColourRasterize,
	void2dGlyphPageTexel,
} from "../glyph";
import { GlyphPageHandle } from "../glyphAtlas";
when (voidColourEmoji) {
	import "../colourEmoji/colourEmoji";
}
when (emcc || js) {
	import { void2dGlyphFaceIsBrowserEmoji } from "../glyph";
}

let boxSlots: Vec<int32> = [0, 0, 0, 0, 0, 0];

export enum ColourGlyph {
	Absent,
	Present,
	Refused,
}

export struct ColourTileBox {
	left: int32;
	top: int32;
	right: int32;
	bottom: int32;
	glyph: ColourGlyph;
	ppem: int32;
}

export function colourBuilt(): boolean {
	return void2dGlyphColourBuilt() != 0;
}

export function hasColourTables(face: int32): boolean {
	return void2dGlyphColourFace(face) != 0;
}

export function drawsInColour(face: int32): boolean {
	when (emcc || js) {
		if (void2dGlyphFaceIsBrowserEmoji(face)) { return true; }
	}
	return hasColourTables(face);
}

export function isColourOnly(face: int32): boolean {
	return void2dGlyphColourOnly(face) != 0;
}

export function colourTileBox(face: int32, glyph: int32, sizePx: float32): ColourTileBox {
	void2dGlyphColourBox(face, glyph, sizePx, boxSlots);
	const status: ColourGlyph = boxSlots[4] == 1
		? ColourGlyph.Present
		: boxSlots[4] == 0 ? ColourGlyph.Absent : ColourGlyph.Refused;
	return {
		left: boxSlots[0],
		top: boxSlots[1],
		right: boxSlots[2],
		bottom: boxSlots[3],
		glyph: status,
		ppem: boxSlots[5],
	};
}

export function colourRasterize(
	face: int32,
	glyph: int32,
	sizePx: float32,
	page: GlyphPageHandle,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
): int32 {
	return void2dGlyphColourRasterize(face, glyph, sizePx, page as int32, x, y, width, height);
}

export function colourLayerCount(face: int32, glyph: int32): int32 {
	return void2dGlyphColourLayerCount(face, glyph);
}

export function colourLayerGlyph(face: int32, glyph: int32, index: int32): int32 {
	return void2dGlyphColourLayerGlyph(face, glyph, index);
}

export function colourLayerRgba(face: int32, glyph: int32, index: int32): uint32 {
	return void2dGlyphColourLayerRgba(face, glyph, index);
}

export function pageTexel(page: GlyphPageHandle, x: int32, y: int32): int32 {
	return void2dGlyphPageTexel(page as int32, x, y);
}
