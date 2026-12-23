import {
	void2dGlyphPageClear,
	void2dGlyphPageClearBox,
	void2dGlyphPageCreate,
	void2dGlyphPageImage,
} from "../glyph";
import {
	ShelfAllocation,
	allocate as allocateSlot,
	clear as clearSlots,
	deallocate,
} from "../shelfAtlas";
import { doorImageReadThisFrame } from "../../gpu/doorGpu.ms";
import {
	GLYPH_GUTTER,
	GlyphAtlas,
	GlyphPage,
	GlyphTile,
	NO_GLYPH_PAGE,
	PageKind,
} from "./atlas";
import { AtlasError } from "./errors";
import { newPage } from "./pages";
import { forget, release } from "./tiles";

// Gives a placed tile's slot back to its page with its texels zeroed, so a later tile there, or
// one beside it sampling its 1 px gutter, reads no stale coverage.
function freeSlot(atlas: GlyphAtlas, index: int32): void {
	const t: GlyphTile = atlas.tiles[index];
	if (t.page == NO_GLYPH_PAGE || t.width <= 0 || t.height <= 0) { return; }
	const p: int32 = t.page as int32;
	const corner: int32 = t.y * atlas.pageSize + t.x;
	const slot: ShelfAllocation | null = atlas.pages[p].allocations.get(corner);
	if (slot == null) {
		console.log(`void2d glyph atlas: tile ${index} at ${t.x},${t.y} on page ${p} holds no slot`);
		unreachable;
	}
	atlas.pages[p].slots.deallocate(slot.id, slot.generation);
	atlas.pages[p].allocations.delete(corner);
	atlas.pages[p].placedArea -= (t.width + GLYPH_GUTTER) * (t.height + GLYPH_GUTTER);
	void2dGlyphPageClearBox(atlas.pages[p].handle as int32, slot.x, slot.y, slot.width, slot.height);
}

export function discard(this atlas: GlyphAtlas, index: int32): void {
	if (atlas.tiles[index].refs != 1) {
		atlas.release(index);
		return;
	}
	freeSlot(atlas, index);
	forget(atlas, index);
	atlas.rasterizations = atlas.rasterizations - 1;
}

function liveTilesOn(atlas: GlyphAtlas, page: GlyphPage): int32 {
	let live: int32 = 0;
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		if (atlas.tiles[i].page == page && atlas.tiles[i].refs > 0) { live = live + 1; }
	}
	return live;
}

// A page a replay read this frame takes no queue write until the frame's submit
// (webgpu/validate.ms writeTextureRefusal), so a new tile goes elsewhere.
function writable(atlas: GlyphAtlas, page: int32): boolean {
	const image: uint32 = void2dGlyphPageImage(atlas.pages[page].handle as int32);
	return image == 0 || doorImageReadThisFrame(image) == 0;
}

function placeOnPage(
	atlas: GlyphAtlas,
	page: GlyphPage,
	width: int32,
	height: int32,
): Result<[int32, int32], AtlasError> {
	const slot: ShelfAllocation | null = atlas.pages[page as int32].slots.allocateSlot(width, height);
	if (slot == null) { return Result.err(AtlasError.Full); }
	atlas.pages[page as int32].allocations.set(slot.y * atlas.pageSize + slot.x, slot);
	atlas.pages[page as int32].placedArea += width * height;
	return Result.ok([slot.x, slot.y]);
}

function reclaimPage(atlas: GlyphAtlas, kind: PageKind): Result<GlyphPage, AtlasError> {
	for (let p = 0; p < (atlas.pages.length as int32); p++) {
		const page: GlyphPage = p as GlyphPage;
		if (atlas.pages[p].kind != kind || !writable(atlas, p)) { continue; }
		if (atlas.pages[p].drawnFrame == atlas.frame) { continue; }
		if (liveTilesOn(atlas, page) != 0) { continue; }
		for (let i = 0; i < (atlas.tiles.length as int32); i++) {
			if (atlas.tiles[i].page == page) { forget(atlas, i); }
		}
		atlas.pages[p].slots.clearSlots();
		atlas.pages[p].allocations = new Map<int32, ShelfAllocation>();
		atlas.pages[p].placedArea = 0;
		void2dGlyphPageClear(atlas.pages[p].handle as int32);
		atlas.reclaims = atlas.reclaims + 1;
		return Result.ok(page);
	}
	return Result.err(AtlasError.Full);
}

export function allocate(
	atlas: GlyphAtlas,
	kind: PageKind,
	width: int32,
	height: int32,
): Result<[GlyphPage, int32, int32], AtlasError> {
	const w: int32 = width + GLYPH_GUTTER;
	const h: int32 = height + GLYPH_GUTTER;
	if (w > atlas.pageSize || h > atlas.pageSize) { return Result.err(AtlasError.TooLarge); }
	for (let p = 0; p < (atlas.pages.length as int32); p++) {
		if (atlas.pages[p].kind != kind || !writable(atlas, p)) { continue; }
		const placed = placeOnPage(atlas, p as GlyphPage, w, h);
		if (placed.ok) { return Result.ok([p as GlyphPage, placed.value[0], placed.value[1]]); }
	}
	let page: GlyphPage = NO_GLYPH_PAGE;
	const handle: int32 = (atlas.pages.length as int32) < atlas.maxPages
		? void2dGlyphPageCreate(atlas.pageSize, kind as int32)
		: -1;
	if (handle >= 0) {
		atlas.pages.push(newPage(atlas, kind, handle));
		page = ((atlas.pages.length as int32) - 1) as GlyphPage;
	} else {
		const reclaimed = reclaimPage(atlas, kind);
		if (!reclaimed.ok) { return evictForRoom(atlas, kind, w, h); }
		page = reclaimed.value;
	}
	const spot = try placeOnPage(atlas, page, w, h);
	return Result.ok([page, spot[0], spot[1]]);
}

// At the page cap with no page free of live tiles: frees cached tiles no label holds, those
// released longest ago first, until one of their pages has room (WebRender's texture cache
// evicts its least recently used entries from etagere pages the same way). A tile released in
// this frame may still be drawn from in it, so only tiles released before it are taken.
function evictForRoom(
	atlas: GlyphAtlas,
	kind: PageKind,
	w: int32,
	h: int32,
): Result<[GlyphPage, int32, int32], AtlasError> {
	let dead: Vec<int32> = new Array(0);
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		const t: GlyphTile = atlas.tiles[i];
		if (t.page == NO_GLYPH_PAGE || t.refs != 0 || t.released < 0 || t.released >= atlas.frame) { continue; }
		if (atlas.pages[t.page as int32].kind == kind && writable(atlas, t.page as int32)) { dead.push(i); }
	}
	dead.sort((a, b) => atlas.tiles[a].released - atlas.tiles[b].released);
	for (const i of dead) {
		const page: GlyphPage = atlas.tiles[i].page;
		freeSlot(atlas, i);
		forget(atlas, i);
		atlas.evictions = atlas.evictions + 1;
		const spot = placeOnPage(atlas, page, w, h);
		if (spot.ok) { return Result.ok([page, spot.value[0], spot.value[1]]); }
	}
	return Result.err(AtlasError.Full);
}
