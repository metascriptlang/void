import { void2dGlyphPageHeight, void2dGlyphPageSize } from "../glyph";
import { GlyphAtlas, GlyphPage, GlyphTile, NO_GLYPH_PAGE } from "./atlas";
import { AtlasError, transientRefusal } from "./errors";

export struct TileSpot {
	page: GlyphPage;
	x: int32;
	y: int32;
}

export struct TileBox {
	left: int32;
	top: int32;
	width: int32;
	height: int32;
}

export function hasArea(corners: Readonly<Span<int32>>): boolean {
	return corners[2] > corners[0] && corners[3] > corners[1];
}

export function boxOf(corners: Readonly<Span<int32>>): TileBox {
	return {
		left: corners[0],
		top: corners[1],
		width: Math.max(corners[2] - corners[0], 0),
		height: Math.max(corners[3] - corners[1], 0),
	};
}

export function inked(this box: TileBox): boolean {
	return box.width > 0 && box.height > 0;
}

export function release(this atlas: GlyphAtlas, index: int32): void {
	if (atlas.tiles[index].refs > 0) {
		atlas.tiles[index].refs = atlas.tiles[index].refs - 1;
		if (atlas.tiles[index].refs == 0) { atlas.tiles[index].released = atlas.frame; }
	}
}

export function forget(this atlas: GlyphAtlas, index: int32): void {
	atlas.index.delete(atlas.tiles[index].key);
	atlas.tiles[index].page = NO_GLYPH_PAGE;
	atlas.tiles[index].refs = -1;
	atlas.freeTiles.push(index);
}

function dropUnusedEmpties(this atlas: GlyphAtlas): void {
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		if (
			atlas.tiles[i].page == NO_GLYPH_PAGE &&
			atlas.tiles[i].refs == 0 &&
			i != atlas.emptyTile
		) {
			atlas.forget(i);
		}
	}
}

export function record(
	this atlas: GlyphAtlas,
	packedKey: uint64,
	spot: TileSpot,
	box: TileBox,
): int32 {
	let perX: float32 = 0.0;
	let perY: float32 = 0.0;
	if (spot.page == NO_GLYPH_PAGE) {
		atlas.dropUnusedEmpties();
	} else {
		const handle: int32 = atlas.pages[spot.page as int32].handle as int32;
		perX = 1.0 / (void2dGlyphPageSize(handle) as float32);
		perY = 1.0 / (void2dGlyphPageHeight(handle) as float32);
	}
	const tile: GlyphTile = {
		page: spot.page,
		x: spot.x,
		y: spot.y,
		width: box.width,
		height: box.height,
		left: box.left,
		top: box.top,
		u0: (spot.x as float32) * perX,
		v0: (spot.y as float32) * perY,
		u1: ((spot.x + box.width) as float32) * perX,
		v1: ((spot.y + box.height) as float32) * perY,
		refs: 1,
		released: -1,
		key: packedKey,
	};
	let index: int32 = atlas.tiles.length as int32;
	if ((atlas.freeTiles.length as int32) > 0) {
		index = atlas.freeTiles.pop();
		atlas.tiles[index] = tile;
	} else {
		atlas.tiles.push(tile);
	}
	atlas.index.set(packedKey, index);
	return index;
}

export function retainEmpty(this atlas: GlyphAtlas): int32 {
	atlas.rasterizations = atlas.rasterizations + 1;
	if (atlas.emptyTile >= 0) {
		atlas.tiles[atlas.emptyTile].refs = atlas.tiles[atlas.emptyTile].refs + 1;
		return atlas.emptyTile;
	}
	atlas.tiles.push({
		page: NO_GLYPH_PAGE,
		x: 0,
		y: 0,
		width: 0,
		height: 0,
		left: 0,
		top: 0,
		u0: 0.0,
		v0: 0.0,
		u1: 0.0,
		v1: 0.0,
		refs: 1,
		released: -1,
		key: 0xFFFFFFFFFFFFFFFF,
	});
	atlas.emptyTile = (atlas.tiles.length as int32) - 1;
	return atlas.emptyTile;
}

export function refuseKey(
	this atlas: GlyphAtlas,
	packedKey: uint64,
	error: AtlasError,
): Result<int32, AtlasError> {
	if (!transientRefusal(error)) { atlas.refused.set(packedKey, error); }
	return Result.err(error);
}
