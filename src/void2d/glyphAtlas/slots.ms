import {
	void2dGlyphPageClear,
	void2dGlyphPageClearBox,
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
import { overflowsPage, placeAlone } from "./alone";
import { addPage } from "./pages";
import { TileBox, TileSpot, forget, inked, release } from "./tiles";
import { stopIn } from "../stop";
import { ImageId, NO_IMAGE } from "../../gpu/handles";

// Gives a placed tile's slot back to its page with its texels zeroed, so a later tile there, or
// one beside it sampling its 1 px gutter, reads no stale coverage.
function freeSlot(this atlas: GlyphAtlas, index: int32): void {
	const t: GlyphTile = atlas.tiles[index];
	if (t.page == NO_GLYPH_PAGE || t.width <= 0 || t.height <= 0) { return; }
	const p: int32 = t.page as int32;
	const corner: int32 = t.y * atlas.pageSize + t.x;
	const slot: ShelfAllocation | null = atlas.pages[p].allocations.get(corner);
	if (slot == null) {
		stopIn("glyph atlas", `tile ${index} at ${t.x},${t.y} on page ${p} holds no slot`);
	}
	atlas.pages[p].slots.deallocate(slot.id, slot.generation);
	atlas.pages[p].allocations.delete(corner);
	atlas.pages[p].placedArea -= (t.width + GLYPH_GUTTER) * (t.height + GLYPH_GUTTER);
	void2dGlyphPageClearBox(
		atlas.pages[p].handle as int32, slot.x, slot.y, slot.width, slot.height,
	);
}

export function discard(this atlas: GlyphAtlas, index: int32): void {
	if (atlas.tiles[index].refs != 1) {
		atlas.release(index);
		return;
	}
	atlas.freeSlot(index);
	atlas.forget(index);
	atlas.rasterizations = atlas.rasterizations - 1;
}

function holdsLive(this atlas: GlyphAtlas, page: GlyphPage): boolean {
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		if (atlas.tiles[i].page == page && atlas.tiles[i].refs > 0) { return true; }
	}
	return false;
}

// A page a replay read this frame takes no queue write until the frame's submit
// (webgpu/validate.ms writeTextureRefusal), so a new tile goes elsewhere.
function takesTiles(this atlas: GlyphAtlas, page: int32, kind: PageKind): boolean {
	if (atlas.pages[page].kind != kind || atlas.pages[page].alone) { return false; }
	const image: ImageId = void2dGlyphPageImage(atlas.pages[page].handle as int32);
	return image == NO_IMAGE || doorImageReadThisFrame(image) == 0;
}

function placeOnPage(
	this atlas: GlyphAtlas,
	page: GlyphPage,
	width: int32,
	height: int32,
): TileSpot | null {
	const p: int32 = page as int32;
	const slot: ShelfAllocation | null = atlas.pages[p].slots.allocateSlot(width, height);
	if (slot == null) { return null; }
	atlas.pages[p].allocations.set(slot.y * atlas.pageSize + slot.x, slot);
	atlas.pages[p].placedArea += width * height;
	return { page: page, x: slot.x, y: slot.y };
}

function reclaimPage(this atlas: GlyphAtlas, kind: PageKind): GlyphPage | null {
	for (let p = 0; p < (atlas.pages.length as int32); p++) {
		const page: GlyphPage = p as GlyphPage;
		if (!atlas.takesTiles(p, kind)) { continue; }
		if (atlas.pages[p].drawnFrame == atlas.frame || atlas.holdsLive(page)) { continue; }
		for (let i = 0; i < (atlas.tiles.length as int32); i++) {
			if (atlas.tiles[i].page == page) { atlas.forget(i); }
		}
		atlas.pages[p].slots.clearSlots();
		atlas.pages[p].allocations = new Map<int32, ShelfAllocation>();
		atlas.pages[p].placedArea = 0;
		void2dGlyphPageClear(atlas.pages[p].handle as int32);
		atlas.reclaims = atlas.reclaims + 1;
		return page;
	}
	return null;
}

// At the page cap with no page free of live tiles: frees cached tiles no label holds, those
// released longest ago first, until one of their pages has room (WebRender's texture cache
// evicts its least recently used entries from etagere pages the same way). A tile released in
// this frame may still be drawn from in it, so only tiles released before it are taken.
function evictForRoom(
	this atlas: GlyphAtlas,
	kind: PageKind,
	width: int32,
	height: int32,
): TileSpot | null {
	let dead: Vec<int32> = new Array(0);
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		const t: GlyphTile = atlas.tiles[i];
		if (t.page == NO_GLYPH_PAGE || t.refs != 0) { continue; }
		if (t.released < 0 || t.released >= atlas.frame) { continue; }
		const page: int32 = t.page as int32;
		if (atlas.takesTiles(page, kind)) { dead.push(i); }
	}
	dead.sort((a, b) => atlas.tiles[a].released - atlas.tiles[b].released);
	for (const i of dead) {
		const page: GlyphPage = atlas.tiles[i].page;
		atlas.freeSlot(i);
		atlas.forget(i);
		atlas.evictions = atlas.evictions + 1;
		const spot: TileSpot | null = atlas.placeOnPage(page, width, height);
		if (spot !== null) { return spot; }
	}
	return null;
}

export function allocate(
	this atlas: GlyphAtlas,
	kind: PageKind,
	width: int32,
	height: int32,
): Result<TileSpot, AtlasError> {
	const w: int32 = width + GLYPH_GUTTER;
	const h: int32 = height + GLYPH_GUTTER;
	if (w > atlas.pageSize || h > atlas.pageSize) { return Result.err(AtlasError.TooLarge); }
	for (let p = 0; p < (atlas.pages.length as int32); p++) {
		if (!atlas.takesTiles(p, kind)) { continue; }
		const spot: TileSpot | null = atlas.placeOnPage(p as GlyphPage, w, h);
		if (spot !== null) { return Result.ok(spot); }
	}
	let page: GlyphPage | null = atlas.addPage(kind);
	if (page === null) { page = atlas.reclaimPage(kind); }
	const spot: TileSpot | null = page === null
		? atlas.evictForRoom(kind, w, h)
		: atlas.placeOnPage(page, w, h);
	if (spot === null) { return Result.err(AtlasError.Full); }
	return Result.ok(spot);
}

export function placeTile(
	this atlas: GlyphAtlas,
	kind: PageKind,
	box: TileBox,
): Result<TileSpot, AtlasError> {
	if (!box.inked()) { return Result.ok({ page: NO_GLYPH_PAGE, x: 0, y: 0 }); }
	if (box.overflowsPage(atlas)) { return atlas.placeAlone(kind, box); }
	return atlas.allocate(kind, box.width, box.height);
}
