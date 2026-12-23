import { COLOUR_RASTER_NO_MEMORY, void2dGlyphColourRasterize } from "../glyph";
import { GlyphKey, cached } from "./acquire";
import { GlyphAtlas, GlyphTile, PageKind } from "./atlas";
import { acquireBlank } from "./blank";
import { AtlasError, transientRefusal } from "./errors";
import { pageHandle } from "./pages";
import { discard } from "./slots";

export function colourKey(face: int32, glyph: int32, sizePx: float32): GlyphKey {
	return {
		kind: PageKind.Rgba,
		face: face,
		glyph: glyph,
		sizePx: sizePx,
		variant: 0,
		outline: 0,
	};
}

function colourRasterRefusal(code: int32): AtlasError {
	return code == COLOUR_RASTER_NO_MEMORY
		? AtlasError.ColourNoMemory
		: AtlasError.ColourRefused;
}

test "colour raster allocation errors stay distinct from permanent refusals" {
	assert colourRasterRefusal(5) == AtlasError.ColourNoMemory;
	assert transientRefusal(colourRasterRefusal(5));
	assert colourRasterRefusal(4) == AtlasError.ColourRefused;
	assert !transientRefusal(colourRasterRefusal(4));
	assert colourRasterRefusal(1) == AtlasError.ColourRefused;
}

export const COLOUR_BUCKET_LIMIT: float32 = 16384.0;

export function colourBucket(sizePx: float32): float32 {
	if (!(sizePx > 1.0) || sizePx >= COLOUR_BUCKET_LIMIT) { return sizePx; }
	let rung: int32 = 1;
	while ((rung as float32) < sizePx) { rung = (rung * 5 + 3) / 4; }
	return rung as float32;
}

export function acquireColour(
	this atlas: GlyphAtlas,
	key: GlyphKey,
	width: int32,
	height: int32,
	left: int32,
	top: int32,
): Result<int32, AtlasError> {
	const hit: boolean = atlas.cached(key);
	const index: int32 = try atlas.acquireBlank(key, width, height, left, top);
	if (hit || width <= 0 || height <= 0) { return Result.ok(index); }
	const t: GlyphTile = atlas.tiles[index];
	const code: int32 = void2dGlyphColourRasterize(
		key.face, key.glyph, key.sizePx,
		atlas.pageHandle(t.page) as int32, t.x, t.y, width, height,
	);
	if (code != 0) {
		atlas.discard(index);
		return Result.err(colourRasterRefusal(code));
	}
	atlas.colourRasterizations = atlas.colourRasterizations + 1;
	return Result.ok(index);
}
