import { GlyphAtlas, GlyphTile, NO_GLYPH_PAGE } from "./atlas";
import { AtlasError, transientRefusal } from "./errors";

export function release(this atlas: GlyphAtlas, index: int32): void {
	if (atlas.tiles[index].refs > 0) {
		atlas.tiles[index].refs = atlas.tiles[index].refs - 1;
		if (atlas.tiles[index].refs == 0) { atlas.tiles[index].released = atlas.frame; }
	}
}

export function forget(atlas: GlyphAtlas, index: int32): void {
	atlas.index.delete(atlas.tiles[index].key);
	atlas.tiles[index].page = NO_GLYPH_PAGE;
	atlas.tiles[index].refs = -1;
	atlas.freeTiles.push(index);
}

function dropUnusedEmpties(atlas: GlyphAtlas): void {
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		if (atlas.tiles[i].page == NO_GLYPH_PAGE && atlas.tiles[i].refs == 0 && i != atlas.emptyTile) {
			forget(atlas, i);
		}
	}
}

export function record(this atlas: GlyphAtlas, packedKey: uint64, tile: GlyphTile): int32 {
	if (tile.page == NO_GLYPH_PAGE) { dropUnusedEmpties(atlas); }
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
		page: NO_GLYPH_PAGE, x: 0, y: 0, width: 0, height: 0, left: 0, top: 0, refs: 1, released: -1,
		key: 0xFFFFFFFFFFFFFFFF,
	});
	atlas.emptyTile = (atlas.tiles.length as int32) - 1;
	return atlas.emptyTile;
}

export function refuseKey(
	this atlas: GlyphAtlas, packedKey: uint64, error: AtlasError,
): Result<int32, AtlasError> {
	if (!transientRefusal(error)) { atlas.refused.set(packedKey, error); }
	return Result.err(error);
}
