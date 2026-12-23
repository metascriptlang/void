import {
	BLIT_BAD_HANDLE,
	BLIT_OUTSIDE_PAGE,
	BLIT_WRONG_PAGE_KIND,
	void2dGlyphPageBlitMask,
	void2dGlyphPageKindBuilt,
} from "../glyph";
import { GlyphKey, fitsKey, packed, retainKey } from "./acquire";
import { GlyphAtlas, GlyphTile, PageKind } from "./atlas";
import { AtlasError, unknownCode } from "./errors";
import { allocate, discard } from "./slots";
import { record } from "./tiles";

export function maskKey(icon: int32, width: int32, height: int32): GlyphKey {
	return {
		kind: PageKind.Mask, face: icon, glyph: height, sizePx: width as float32, variant: 0,
		outline: 0,
	};
}

export function retainMask(this atlas: GlyphAtlas, key: GlyphKey): int32 {
	if (key.kind != PageKind.Mask || !key.fitsKey()) { return -1; }
	return atlas.retainKey(key.packed());
}

function maskBlitRefusal(code: int32): AtlasError {
	return match (code) {
		BLIT_BAD_HANDLE => AtlasError.MaskBadHandle,
		BLIT_WRONG_PAGE_KIND => AtlasError.MaskWrongPageKind,
		BLIT_OUTSIDE_PAGE => AtlasError.MaskOutsidePage,
		_ => unknownCode("mask blit", code),
	};
}

export function reserveMask(
	this atlas: GlyphAtlas,
	key: GlyphKey,
	width: int32,
	height: int32,
): Result<int32, AtlasError> {
	if (key.kind != PageKind.Mask) { return Result.err(AtlasError.KindNotBuilt); }
	if (void2dGlyphPageKindBuilt(key.kind as int32) == 0) {
		return Result.err(AtlasError.KindNotBuilt);
	}
	if (key.variant != 0) { return Result.err(AtlasError.VariantOutOfRange); }
	if (width < 1 || height < 1) { return Result.err(AtlasError.MaskBadShape); }
	if (!key.fitsKey()) { return Result.err(AtlasError.TooLarge); }
	return atlas.reserveKey(key.packed(), width, height);
}

export function reserveKey(
	this atlas: GlyphAtlas,
	packedKey: uint64,
	width: int32,
	height: int32,
): Result<int32, AtlasError> {
	const placed = try allocate(atlas, PageKind.Coverage, width, height);
	atlas.rasterizations = atlas.rasterizations + 1;
	return Result.ok(atlas.record(packedKey, {
		page: placed[0],
		x: placed[1],
		y: placed[2],
		width: width,
		height: height,
		left: 0,
		top: 0,
		refs: 1, released: -1,
		key: packedKey,
	}));
}

export function fillMask(
	this atlas: GlyphAtlas,
	index: int32,
	alpha: Vec<uint8>,
): Result<boolean, AtlasError> {
	const tile: GlyphTile = atlas.tiles[index];
	if ((alpha.length as int32) != tile.width * tile.height) {
		return Result.err(AtlasError.MaskBadShape);
	}
	const code: int32 = void2dGlyphPageBlitMask(
		atlas.pages[tile.page as int32].handle as int32, tile.x, tile.y,
		tile.width, tile.height, alpha, tile.width);
	if (code != 0) { return Result.err(maskBlitRefusal(code)); }
	return Result.ok(true);
}

export function acquireMask(
	this atlas: GlyphAtlas,
	key: GlyphKey,
	width: int32,
	height: int32,
	alpha: Vec<uint8>,
): Result<int32, AtlasError> {
	if (key.kind != PageKind.Mask) { return Result.err(AtlasError.KindNotBuilt); }
	if (void2dGlyphPageKindBuilt(key.kind as int32) == 0) {
		return Result.err(AtlasError.KindNotBuilt);
	}
	if (key.variant != 0) { return Result.err(AtlasError.VariantOutOfRange); }
	const held: int32 = atlas.retainMask(key);
	if (held >= 0) { return Result.ok(held); }
	if (width < 1 || height < 1 || (alpha.length as int32) != width * height) {
		return Result.err(AtlasError.MaskBadShape);
	}
	const index: int32 = try atlas.reserveMask(key, width, height);
	const filled = atlas.fillMask(index, alpha);
	if (!filled.ok) {
		atlas.discard(index);
		return Result.err(filled.error);
	}
	return Result.ok(index);
}
