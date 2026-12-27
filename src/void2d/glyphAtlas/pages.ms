import {
	void2dGlyphPageBytes,
	void2dGlyphPageCreate,
	void2dGlyphPageTakeUpload,
} from "../glyph";
import { ShelfAllocation, ShelfAtlas } from "../shelfAtlas";
import {
	AtlasPage,
	GlyphAtlas,
	GlyphPage,
	GlyphPageHandle,
	NO_GLYPH_PAGE_HANDLE,
	PageKind,
} from "./atlas";

export function pushPage(
	this atlas: GlyphAtlas, kind: PageKind, width: int32, height: int32, alone: boolean,
): GlyphPage | null {
	const handle: int32 = void2dGlyphPageCreate(width, kind as int32, height);
	if (handle < 0) { return null; }
	const page: AtlasPage = {
		kind: kind,
		handle: handle as GlyphPageHandle,
		slots: ShelfAtlas.create(width, height),
		allocations: new Map<int32, ShelfAllocation>(),
		drawnFrame: -1,
		placedArea: 0,
		alone: alone,
	};
	for (let p: int32 = 0; p < (atlas.pages.length as int32); p++) {
		if (atlas.pages[p].handle == NO_GLYPH_PAGE_HANDLE) {
			atlas.pages[p] = page;
			return p as GlyphPage;
		}
	}
	atlas.pages.push(page);
	return ((atlas.pages.length as int32) - 1) as GlyphPage;
}

export function addPage(this atlas: GlyphAtlas, kind: PageKind): GlyphPage | null {
	let shared: int32 = 0;
	for (const page of atlas.pages) { if (!page.alone) { shared = shared + 1; } }
	if (shared >= atlas.maxPages) { return null; }
	return atlas.pushPage(kind, atlas.pageSize, atlas.pageSize, false);
}

export function ensurePage(this atlas: GlyphAtlas): GlyphPageHandle {
	for (let p = 0; p < (atlas.pages.length as int32); p++) {
		if (atlas.pages[p].kind == PageKind.Coverage && !atlas.pages[p].alone) { return atlas.pages[p].handle; }
	}
	const added: GlyphPage | null = atlas.addPage(PageKind.Coverage);
	return added === null ? NO_GLYPH_PAGE_HANDLE : atlas.pageHandle(added);
}

export function pageCount(this atlas: GlyphAtlas): int32 {
	return atlas.pages.length as int32;
}

export function pageKind(this atlas: GlyphAtlas, page: GlyphPage): PageKind {
	return atlas.pages[page as int32].kind;
}

export function pageHandle(this atlas: GlyphAtlas, page: GlyphPage): GlyphPageHandle {
	return atlas.pages[page as int32].handle;
}

export function markDrawn(this atlas: GlyphAtlas, page: GlyphPage): void {
	atlas.pages[page as int32].drawnFrame = atlas.frame;
}

export function takePageUpload(this atlas: GlyphAtlas, page: GlyphPage): boolean {
	return void2dGlyphPageTakeUpload(atlas.pages[page as int32].handle as int32) != 0;
}

export function pagesOfKind(this atlas: GlyphAtlas, kind: PageKind): int32 {
	let pages: int32 = 0;
	for (const page of atlas.pages) {
		if (page.kind == kind && page.handle != NO_GLYPH_PAGE_HANDLE) { pages = pages + 1; }
	}
	return pages;
}

export function occupancy(this atlas: GlyphAtlas, page: GlyphPage): float32 {
	const side: float32 = atlas.pageSize as float32;
	return (atlas.pages[page as int32].placedArea as float32) / (side * side);
}

export function bytesOfKind(this atlas: GlyphAtlas, kind: PageKind): int32 {
	let bytes: int32 = 0;
	for (const page of atlas.pages) {
		if (page.kind == kind) { bytes = bytes + void2dGlyphPageBytes(page.handle as int32); }
	}
	return bytes;
}

export function residentBytes(this atlas: GlyphAtlas): int32 {
	let bytes: int32 = 0;
	for (const page of atlas.pages) {
		bytes = bytes + void2dGlyphPageBytes(page.handle as int32);
	}
	return bytes;
}
