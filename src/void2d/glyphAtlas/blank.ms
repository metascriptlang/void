import { GlyphKey, fitsKey, kindRefusal, onlyOversize, packed, retained } from "./acquire";
import { GlyphAtlas, PageKind } from "./atlas";
import { AtlasError } from "./errors";
import { placeTile } from "./slots";
import { TileBox, TileSpot, inked, record, retainEmpty } from "./tiles";

export function acquireBlank(
	this atlas: GlyphAtlas,
	key: GlyphKey,
	width: int32,
	height: int32,
	left: int32,
	top: int32,
): Result<int32, AtlasError> {
	const refusal = key.kindRefusal(PageKind.Rgba);
	if (refusal !== null) { return Result.err(refusal); }
	const box: TileBox = {
		left: left,
		top: top,
		width: Math.max(width, 0),
		height: Math.max(height, 0),
	};
	if (!key.fitsKey()) {
		if (key.onlyOversize() && !box.inked()) { return Result.ok(atlas.retainEmpty()); }
		return Result.err(AtlasError.TooLarge);
	}
	const packedKey: uint64 = key.packed();
	const held = atlas.retained(packedKey);
	if (held !== null) { return Result.ok(held); }
	const spot: TileSpot = try atlas.placeTile(PageKind.Rgba, box);
	atlas.rasterizations = atlas.rasterizations + 1;
	return Result.ok(atlas.record(packedKey, spot, box));
}
