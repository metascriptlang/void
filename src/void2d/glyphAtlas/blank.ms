import { void2dGlyphPageKindBuilt } from "../glyph";
import { GlyphKey, fitsKey, onlyOversize, packed } from "./acquire";
import { GlyphAtlas, GlyphPage, NO_GLYPH_PAGE, PageKind } from "./atlas";
import { AtlasError } from "./errors";
import { allocate } from "./slots";
import { record, retainEmpty } from "./tiles";

export function acquireBlank(
	this atlas: GlyphAtlas,
	key: GlyphKey,
	width: int32,
	height: int32,
	left: int32,
	top: int32,
): Result<int32, AtlasError> {
	if (key.kind != PageKind.Rgba) { return Result.err(AtlasError.KindNotBuilt); }
	if (void2dGlyphPageKindBuilt(key.kind as int32) == 0) {
		return Result.err(AtlasError.KindNotBuilt);
	}
	if (key.variant != 0) { return Result.err(AtlasError.VariantOutOfRange); }
	if (!key.fitsKey()) {
		if (onlyOversize(key) && (width <= 0 || height <= 0)) {
			return Result.ok(atlas.retainEmpty());
		}
		return Result.err(AtlasError.TooLarge);
	}
	const packedKey: uint64 = key.packed();
	const hit = atlas.index.get(packedKey);
	if (hit !== null) {
		atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
		return Result.ok(hit);
	}
	let page: GlyphPage = NO_GLYPH_PAGE;
	let x: int32 = 0;
	let y: int32 = 0;
	if (width > 0 && height > 0) {
		const placed = try allocate(atlas, key.kind, width, height);
		page = placed[0];
		x = placed[1];
		y = placed[2];
	}
	atlas.rasterizations = atlas.rasterizations + 1;
	return Result.ok(atlas.record(packedKey, {
		page: page,
		x: x,
		y: y,
		width: width > 0 ? width : 0,
		height: height > 0 ? height : 0,
		left: left,
		top: top,
		refs: 1, released: -1,
		key: packedKey,
	}));
}
