import { void2dGlyphPageRelease } from "../glyph";
import { ShelfAllocation, ShelfAtlas } from "../shelfAtlas";
import { AtlasError } from "./errors";
import { stop } from "../stop";

export const GLYPH_GUTTER: int32 = 1;
export const GLYPH_PAGE_SIZE: int32 = 1024;

export type GlyphPage = distinct int32;
export type GlyphPageHandle = distinct int32;
@delegate export function `==`(this a: GlyphPage, b: GlyphPage): boolean;
@delegate export function `==`(this a: GlyphPageHandle, b: GlyphPageHandle): boolean;
export const NO_GLYPH_PAGE: GlyphPage = (-1) as GlyphPage;
export const NO_GLYPH_PAGE_HANDLE: GlyphPageHandle = (-1) as GlyphPageHandle;

export enum PageKind {
	Coverage,
	Sdf,
	Rgba,
	Mask,
}

export struct GlyphTile {
	page: GlyphPage;
	x: int32;
	y: int32;
	width: int32;
	height: int32;
	left: int32;
	top: int32;
	u0: float32;
	v0: float32;
	u1: float32;
	v1: float32;
	refs: int32;
	released: int32;
	key: uint64;
}

// `slots` places tiles and frees them one by one (etagere); `allocations` keys each live slot by
// its corner, y * pageSize + x.
export struct AtlasPage {
	kind: PageKind;
	handle: GlyphPageHandle;
	slots: ShelfAtlas;
	allocations: Map<int32, ShelfAllocation>;
	drawnFrame: int32;
	placedArea: int32;
	alone: boolean;
}

export interface GlyphAtlas {
	pageSize: int32;
	maxPages: int32;
	longestSide: int32;
	pages: Vec<AtlasPage>;
	tiles: Vec<GlyphTile>;
	freeTiles: Vec<int32>;
	index: Map<uint64, int32>;
	refused: Map<uint64, AtlasError>;
	rasterizations: int32;
	colourRasterizations: int32;
	outlineRasterizations: int32;
	generations: int32;
	reclaims: int32;
	evictions: int32;
	frame: int32;
	emptyTile: int32;
}

export function create(
	this typeof GlyphAtlas, pageSize: int32, maxPages: int32, longestSide: int32 = pageSize,
): GlyphAtlas {
	return {
		pageSize: pageSize,
		maxPages: maxPages,
		longestSide: longestSide,
		pages: new Array(0),
		tiles: new Array(0),
		freeTiles: new Array(0),
		index: new Map<uint64, int32>(),
		refused: new Map<uint64, AtlasError>(),
		rasterizations: 0,
		colourRasterizations: 0,
		outlineRasterizations: 0,
		generations: 0,
		reclaims: 0,
		evictions: 0,
		frame: 0,
		emptyTile: -1,
	};
}

export function dispose(this atlas: GlyphAtlas): void {
	for (const page of atlas.pages) {
		if (page.handle == NO_GLYPH_PAGE_HANDLE) { continue; }
		if (void2dGlyphPageRelease(page.handle as int32) != 0) {
			stop(`the atlas could not release glyph page ${page.handle as int32}`);
		}
	}
	atlas.pages = new Array(0);
	atlas.tiles = new Array(0);
	atlas.freeTiles = new Array(0);
	atlas.index = new Map<uint64, int32>();
	atlas.refused = new Map<uint64, AtlasError>();
	atlas.emptyTile = -1;
}

export function tile(this atlas: GlyphAtlas, index: int32): GlyphTile {
	return atlas.tiles[index];
}

export function tileSlots(this atlas: GlyphAtlas): int32 {
	return atlas.tiles.length as int32;
}
