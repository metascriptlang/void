import { void2dGlyphPageRelease } from "../glyph";
import {
	GLYPH_GUTTER,
	GlyphAtlas,
	GlyphPage,
	NO_GLYPH_PAGE_HANDLE,
	PageKind,
} from "./atlas";
import { AtlasError } from "./errors";
import { pushPage } from "./pages";
import { TileBox, TileSpot, forget } from "./tiles";

export function overflowsPage(this box: TileBox, atlas: GlyphAtlas): boolean {
	return Math.max(box.width, box.height) + GLYPH_GUTTER > atlas.pageSize;
}

// GPUI gives a tile too large for its shared textures one of its own size
// (gpui_renderer_wgpu/src/wgpu_atlas.rs push_texture @a923622).
export function placeAlone(
	this atlas: GlyphAtlas, kind: PageKind, box: TileBox,
): Result<TileSpot, AtlasError> {
	const width: int32 = box.width + GLYPH_GUTTER;
	const height: int32 = box.height + GLYPH_GUTTER;
	if (Math.max(width, height) > atlas.longestSide) { return Result.err(AtlasError.TooLarge); }
	const page: GlyphPage | null = atlas.pushPage(kind, width, height, true);
	if (page === null) { return Result.err(AtlasError.Full); }
	return Result.ok({ page: page, x: 0, y: 0 });
}

function releaseUnheld(this atlas: GlyphAtlas, page: GlyphPage): void {
	const p: int32 = page as int32;
	if (atlas.pages[p].handle == NO_GLYPH_PAGE_HANDLE) { return; }
	if (atlas.pages[p].drawnFrame == atlas.frame) { return; }
	let last: int32 = -1;
	for (let i: int32 = 0; i < (atlas.tiles.length as int32); i++) {
		if (atlas.tiles[i].page != page) { continue; }
		if (atlas.tiles[i].refs > 0 || atlas.tiles[i].released >= atlas.frame) { return; }
		last = i;
	}
	if (last >= 0) { atlas.forget(last); }
	void2dGlyphPageRelease(atlas.pages[p].handle as int32);
	atlas.pages[p].handle = NO_GLYPH_PAGE_HANDLE;
}

export function beginFrame(this atlas: GlyphAtlas, frame: int32): void {
	atlas.frame = frame;
	for (let p: int32 = 0; p < (atlas.pages.length as int32); p++) {
		if (atlas.pages[p].alone) { atlas.releaseUnheld(p as GlyphPage); }
	}
}
