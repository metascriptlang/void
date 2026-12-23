import {
	void2dGlyphRasterize,
	void2dGlyphPageCreate,
	void2dGlyphPageRelease,
	void2dGlyphPageKindBuilt,
	void2dGlyphPageBytes,
	void2dGlyphPageClear,
	void2dGlyphPageClearBox,
	void2dGlyphPageTakeUpload,
	void2dGlyphPageBlitMask,
	void2dGlyphPageImage,
} from "./glyph";
import { ShelfAtlas, ShelfAllocation, allocate as allocateSlot, deallocate, clear as clearSlots } from "./shelfAtlas";
import { glyphTileBox } from "./glyphBoxes";
import { doorImageReadThisFrame } from "../gpu/doorGpu.ms";

export const SUBPIXEL_VARIANTS: int32 = 4;
export const GLYPH_GUTTER: int32 = 1;
export const GLYPH_PAGE_SIZE: int32 = 1024;

export type GlyphPage = distinct int32;
export type GlyphPageHandle = distinct int32;
@delegate export function `==`(this a: GlyphPage, b: GlyphPage): boolean;
@delegate export function `==`(this a: GlyphPageHandle, b: GlyphPageHandle): boolean;
export const NO_GLYPH_PAGE: GlyphPage = (-1) as GlyphPage;
export const NO_GLYPH_PAGE_HANDLE: GlyphPageHandle = (-1) as GlyphPageHandle;

export enum AtlasError {
	TooLarge,
	Full,
	KindNotBuilt,
	VariantOutOfRange,
	SdfCubicOutline,
	SdfBadHandle,
	SdfWrongPageKind,
	SdfOutsidePage,
	SdfBoxMismatch,
	SdfNoMemory,
	MaskBadHandle,
	MaskWrongPageKind,
	MaskOutsidePage,
	MaskBadShape,

	ColourRefused,
	OutlineTooWide,
	OutlineBadHandle,
	OutlineWrongPageKind,
	OutlineOutsidePage,
	OutlineBoxMismatch,
	OutlineNoMemory,
	OutlineFaceRefused,
	CoverageBadHandle,
	CoverageWrongPageKind,
	CoverageOutsidePage,
	CoverageBoxMismatch,
	ColourNoMemory,
}

export enum PageKind {
	Coverage,
	Sdf,
	Rgba,
	Mask,
}

export struct GlyphKey {
	kind: PageKind;
	face: int32;
	glyph: int32;
	sizePx: float32;
	variant: int32;
	outline: int32;
}

export struct GlyphTile {
	page: GlyphPage;
	x: int32;
	y: int32;
	width: int32;
	height: int32;
	left: int32;
	top: int32;
	refs: int32;
	released: int32;
	key: uint64;
}

export struct PixelPlacement {
	whole: int32;
	variant: int32;
}

// `slots` places tiles and frees them one by one (etagere); `allocations` keys each live slot by
// its corner, y * pageSize + x.
struct AtlasPage {
	kind: PageKind;
	handle: GlyphPageHandle;
	slots: ShelfAtlas;
	allocations: Map<int32, ShelfAllocation>;
	drawnFrame: int32;
	placedArea: int32;
}

export interface GlyphAtlas {
	pageSize: int32;
	maxPages: int32;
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

export function create(this typeof GlyphAtlas, pageSize: int32, maxPages: int32): GlyphAtlas {
	return {
		pageSize: pageSize,
		maxPages: maxPages,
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

export function quantizeX(deviceX: float32): PixelPlacement {
	const variants: float32 = SUBPIXEL_VARIANTS as float32;
	const quarters: int32 = Math.floor(deviceX * variants + 0.5) as int32;
	const whole: int32 = Math.floor((quarters as float32) / variants) as int32;
	return { whole: whole, variant: quarters - whole * SUBPIXEL_VARIANTS };
}

export function snapBaseline(deviceY: float32): int32 {
	return Math.floor(deviceY + 0.5) as int32;
}

export const SIZE_QUANTA_MAX: int32 = 65535;
export const OUTLINE_LANE_MAX: int32 = 255;
export const COVERAGE_OUTLINE_PER_PX: float32 = 4.0;
export const SDF_OUTLINE_PER_TEXEL: float32 = 8.0;

export function sizeQuanta(this key: GlyphKey): int32 {
	const scaled: float32 = key.kind == PageKind.Mask ? key.sizePx : key.sizePx * 64.0;
	if (!(scaled < 2147483000.0)) { return 2147483647; }
	return Math.floor(scaled + 0.5) as int32;
}

function quantaFit(key: GlyphKey, quanta: int32): boolean {
	return quanta >= 0 && quanta <= SIZE_QUANTA_MAX && key.outline >= 0 &&
		key.outline <= OUTLINE_LANE_MAX;
}

export function fitsKey(this key: GlyphKey): boolean {
	return quantaFit(key, key.sizeQuanta());
}

function onlyOversize(key: GlyphKey): boolean {
	return key.outline >= 0 && key.outline <= OUTLINE_LANE_MAX &&
		key.sizeQuanta() > SIZE_QUANTA_MAX;
}

function retainEmpty(this atlas: GlyphAtlas): int32 {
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

function packWith(key: GlyphKey, quanta: int32): uint64 {
	return ((key.face as uint64) << 48) |
		((key.glyph as uint64) << 32) |
		((key.outline as uint64) << 24) |
		((quanta as uint64) << 8) |
		(((key.kind as int32) as uint64) << 4) |
		(key.variant as uint64);
}

export function packed(this key: GlyphKey): uint64 {
	const quanta: int32 = key.sizeQuanta();
	if (!quantaFit(key, quanta)) {
		console.log(
			`void2d glyph atlas: a key of size ${key.sizePx} px and outline lane ${key.outline} ` +
			`does not fit the packed key (size quanta 0..${SIZE_QUANTA_MAX}, ` +
			`lane 0..${OUTLINE_LANE_MAX})`,
		);
		unreachable;
	}
	return packWith(key, quanta);
}

export function maskKey(icon: int32, width: int32, height: int32): GlyphKey {
	return {
		kind: PageKind.Mask, face: icon, glyph: height, sizePx: width as float32, variant: 0,
		outline: 0,
	};
}

export function pageKind(this atlas: GlyphAtlas, page: GlyphPage): PageKind {
	return atlas.pages[page as int32].kind;
}

export function tileSlots(this atlas: GlyphAtlas): int32 {
	return atlas.tiles.length as int32;
}

export function dispose(this atlas: GlyphAtlas): void {
	for (const page of atlas.pages) {
		if (void2dGlyphPageRelease(page.handle as int32) != 0) {
			console.log(`void2d: the atlas could not release glyph page ${page.handle as int32}`);
			unreachable;
		}
	}
	atlas.pages = new Array(0);
	atlas.tiles = new Array(0);
	atlas.freeTiles = new Array(0);
	atlas.index = new Map<uint64, int32>();
	atlas.refused = new Map<uint64, AtlasError>();
	atlas.emptyTile = -1;
}

const COVERAGE_RASTER_BAD_HANDLE: int32 = 1;
const COVERAGE_RASTER_WRONG_PAGE_KIND: int32 = 2;
const COVERAGE_RASTER_OUTSIDE_PAGE: int32 = 3;
const COVERAGE_RASTER_BOX_MISMATCH: int32 = 4;

function coverageRasterRefusal(code: int32): AtlasError {
	if (code == COVERAGE_RASTER_BAD_HANDLE) { return AtlasError.CoverageBadHandle; }
	if (code == COVERAGE_RASTER_WRONG_PAGE_KIND) { return AtlasError.CoverageWrongPageKind; }
	if (code == COVERAGE_RASTER_OUTSIDE_PAGE) { return AtlasError.CoverageOutsidePage; }
	if (code == COVERAGE_RASTER_BOX_MISMATCH) { return AtlasError.CoverageBoxMismatch; }
	console.log(`void2d: the coverage rasterizer returned the unknown code ${code}`);
	unreachable;
}

export function transientRefusal(error: AtlasError): boolean {
	return error == AtlasError.Full || error == AtlasError.SdfNoMemory ||
		error == AtlasError.OutlineNoMemory || error == AtlasError.ColourNoMemory;
}

test "only capacity and allocation failures are transient glyph refusals" {
	assert transientRefusal(AtlasError.Full);
	assert transientRefusal(AtlasError.SdfNoMemory);
	assert transientRefusal(AtlasError.OutlineNoMemory);
	assert transientRefusal(AtlasError.ColourNoMemory);
	assert !transientRefusal(AtlasError.TooLarge);
	assert !transientRefusal(AtlasError.KindNotBuilt);
	assert !transientRefusal(AtlasError.VariantOutOfRange);
	assert !transientRefusal(AtlasError.SdfCubicOutline);
	assert !transientRefusal(AtlasError.ColourRefused);
	assert !transientRefusal(AtlasError.OutlineTooWide);
	assert !transientRefusal(AtlasError.CoverageBadHandle);
}

function refuseKey(
	this atlas: GlyphAtlas, packedKey: uint64, error: AtlasError,
): Result<int32, AtlasError> {
	if (!transientRefusal(error)) { atlas.refused.set(packedKey, error); }
	return Result.err(error);
}

export function pageCount(this atlas: GlyphAtlas): int32 {
	return atlas.pages.length as int32;
}

export function pageHandle(this atlas: GlyphAtlas, page: GlyphPage): GlyphPageHandle {
	return atlas.pages[page as int32].handle;
}

export function beginFrame(this atlas: GlyphAtlas, frame: int32): void {
	atlas.frame = frame;
}

export function markDrawn(this atlas: GlyphAtlas, page: GlyphPage): void {
	atlas.pages[page as int32].drawnFrame = atlas.frame;
}

export function takePageUpload(this atlas: GlyphAtlas, page: GlyphPage): boolean {
	return void2dGlyphPageTakeUpload(atlas.pages[page as int32].handle as int32) != 0;
}

function firstCoveragePage(atlas: GlyphAtlas): int32 {
	for (let p = 0; p < (atlas.pages.length as int32); p++) {
		if (atlas.pages[p].kind == PageKind.Coverage) { return p; }
	}
	return -1;
}

export function ensurePage(this atlas: GlyphAtlas): GlyphPageHandle {
	let first: int32 = firstCoveragePage(atlas);
	if (first < 0 && (atlas.pages.length as int32) < atlas.maxPages) {
		const handle: int32 = void2dGlyphPageCreate(atlas.pageSize, PageKind.Coverage as int32);
		if (handle >= 0) {
			atlas.pages.push(newPage(atlas, PageKind.Coverage, handle));
			first = (atlas.pages.length as int32) - 1;
		}
	}
	return first >= 0 ? atlas.pages[first].handle : NO_GLYPH_PAGE_HANDLE;
}

export function pagesOfKind(this atlas: GlyphAtlas, kind: PageKind): int32 {
	let pages: int32 = 0;
	for (const page of atlas.pages) {
		if (page.kind == kind) { pages = pages + 1; }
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

export function tile(this atlas: GlyphAtlas, index: int32): GlyphTile {
	return atlas.tiles[index];
}

function newPage(atlas: GlyphAtlas, kind: PageKind, handle: int32): AtlasPage {
	return {
		kind: kind, handle: handle as GlyphPageHandle, slots: ShelfAtlas.create(atlas.pageSize, atlas.pageSize),
		allocations: new Map<int32, ShelfAllocation>(), drawnFrame: -1, placedArea: 0,
	};
}

export function release(this atlas: GlyphAtlas, index: int32): void {
	if (atlas.tiles[index].refs > 0) {
		atlas.tiles[index].refs = atlas.tiles[index].refs - 1;
		if (atlas.tiles[index].refs == 0) { atlas.tiles[index].released = atlas.frame; }
	}
}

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

function forget(atlas: GlyphAtlas, index: int32): void {
	atlas.index.delete(atlas.tiles[index].key);
	atlas.tiles[index].page = NO_GLYPH_PAGE;
	atlas.tiles[index].refs = -1;
	atlas.freeTiles.push(index);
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

function allocate(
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

export function acquire(this atlas: GlyphAtlas, key: Borrow<GlyphKey>): Result<int32, AtlasError> {
	if (key.kind != PageKind.Coverage) { return Result.err(AtlasError.KindNotBuilt); }
	if (key.variant < 0 || key.variant >= SUBPIXEL_VARIANTS) {
		return Result.err(AtlasError.VariantOutOfRange);
	}
	if (key.outline != 0) { return Result.err(AtlasError.KindNotBuilt); }
	const quanta: int32 = key.sizeQuanta();
	if (!quantaFit(key, quanta)) {
		if (!onlyOversize(key)) { return Result.err(AtlasError.TooLarge); }
		const huge = glyphTileBox(key.face, key.glyph, key.sizePx, 0.0);
		if (huge[2] > huge[0] && huge[3] > huge[1]) { return Result.err(AtlasError.TooLarge); }
		return Result.ok(atlas.retainEmpty());
	}
	const packedKey: uint64 = packWith(key, quanta);
	const hit = atlas.index.get(packedKey);
	if (hit !== null) {
		atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
		return Result.ok(hit);
	}
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const shift: float32 = (key.variant as float32) / (SUBPIXEL_VARIANTS as float32);
	const box = glyphTileBox(key.face, key.glyph, key.sizePx, shift);
	const left: int32 = box[0];
	const top: int32 = box[1];
	const width: int32 = box[2] - left;
	const height: int32 = box[3] - top;
	let page: GlyphPage = NO_GLYPH_PAGE;
	let x: int32 = 0;
	let y: int32 = 0;
	if (width > 0 && height > 0) {
		const placed = try allocate(atlas, key.kind, width, height);
		page = placed[0];
		x = placed[1];
		y = placed[2];
		const code: int32 = void2dGlyphRasterize(key.face, key.glyph, key.sizePx, shift,
			atlas.pages[page as int32].handle as int32, x, y, width, height);
		if (code != 0) { return atlas.refuseKey(packedKey, coverageRasterRefusal(code)); }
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

export function cached(this atlas: GlyphAtlas, key: GlyphKey): boolean {
	if (!key.fitsKey()) { return false; }
	return atlas.index.get(key.packed()) !== null;
}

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

export function retainMask(this atlas: GlyphAtlas, key: GlyphKey): int32 {
	if (key.kind != PageKind.Mask || !key.fitsKey()) { return -1; }
	return atlas.retainKey(key.packed());
}

export function retainKey(this atlas: GlyphAtlas, packedKey: uint64): int32 {
	const hit = atlas.index.get(packedKey);
	if (hit === null) { return -1; }
	atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
	return hit;
}

function maskBlitRefusal(code: int32): AtlasError {
	if (code == 1) { return AtlasError.MaskBadHandle; }
	if (code == 2) { return AtlasError.MaskWrongPageKind; }
	if (code == 3) { return AtlasError.MaskOutsidePage; }
	console.log(`void2d: the mask blit returned the unknown code ${code}`);
	unreachable;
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

function dropUnusedEmpties(atlas: GlyphAtlas): void {
	for (let i = 0; i < (atlas.tiles.length as int32); i++) {
		if (atlas.tiles[i].page == NO_GLYPH_PAGE && atlas.tiles[i].refs == 0 && i != atlas.emptyTile) {
			forget(atlas, i);
		}
	}
}

function record(this atlas: GlyphAtlas, packedKey: uint64, tile: GlyphTile): int32 {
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

when (voidTextOutline) {
	import { void2dGlyphOutlineRasterize } from "./glyph";
	import { glyphOutlineBox } from "./glyphBoxes";

	function outlineRasterRefusal(code: int32): AtlasError {
		if (code == 1) { return AtlasError.OutlineBadHandle; }
		if (code == 2) { return AtlasError.OutlineWrongPageKind; }
		if (code == 3) { return AtlasError.OutlineOutsidePage; }
		if (code == 4) { return AtlasError.OutlineBoxMismatch; }
		if (code == 5) { return AtlasError.OutlineNoMemory; }
		console.log(`void2d: the outline rasterizer returned the unknown code ${code}`);
		unreachable;
	}

	export function acquireOutline(
		this atlas: GlyphAtlas,
		key: GlyphKey,
	): Result<int32, AtlasError> {
		if (key.kind != PageKind.Coverage || key.outline < 1) {
			return Result.err(AtlasError.KindNotBuilt);
		}
		if (key.variant < 0 || key.variant >= SUBPIXEL_VARIANTS) {
			return Result.err(AtlasError.VariantOutOfRange);
		}
		const widthPx: float32 = (key.outline as float32) / COVERAGE_OUTLINE_PER_PX;
		const shift: float32 = (key.variant as float32) / (SUBPIXEL_VARIANTS as float32);
		if (!key.fitsKey()) {
			if (!onlyOversize(key)) { return Result.err(AtlasError.TooLarge); }
			const huge = glyphOutlineBox(key.face, key.glyph, key.sizePx, 0.0, widthPx);
			if (huge[4] != 0) { return Result.err(AtlasError.OutlineFaceRefused); }
			if (huge[2] > huge[0] && huge[3] > huge[1]) { return Result.err(AtlasError.TooLarge); }
			return Result.ok(atlas.retainEmpty());
		}
		const packedKey: uint64 = key.packed();
		const hit = atlas.index.get(packedKey);
		if (hit !== null) {
			atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
			return Result.ok(hit);
		}
		const known = atlas.refused.get(packedKey);
		if (known !== null) { return Result.err(known); }
		const box = glyphOutlineBox(key.face, key.glyph, key.sizePx, shift, widthPx);
		if (box[4] != 0) { return Result.err(AtlasError.OutlineFaceRefused); }
		const left: int32 = box[0];
		const top: int32 = box[1];
		const width: int32 = box[2] - left;
		const height: int32 = box[3] - top;
		let page: GlyphPage = NO_GLYPH_PAGE;
		let x: int32 = 0;
		let y: int32 = 0;
		if (width > 0 && height > 0) {
			const placed = try allocate(atlas, PageKind.Coverage, width, height);
			page = placed[0];
			x = placed[1];
			y = placed[2];
			const code: int32 = void2dGlyphOutlineRasterize(key.face, key.glyph, key.sizePx, shift,
				widthPx, atlas.pages[page as int32].handle as int32, x, y, width, height);
			if (code != 0) { return atlas.refuseKey(packedKey, outlineRasterRefusal(code)); }
			atlas.outlineRasterizations = atlas.outlineRasterizations + 1;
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
}

when (voidSdfText) {
	import {
		void2dGlyphSdfRasterize,
	} from "./glyph";
	import { glyphSdfBox } from "./glyphBoxes";

	const SDF_RASTER_BAD_HANDLE: int32 = 1;
	const SDF_RASTER_WRONG_PAGE_KIND: int32 = 2;
	const SDF_RASTER_OUTSIDE_PAGE: int32 = 3;
	const SDF_RASTER_BOX_MISMATCH: int32 = 4;
	const SDF_RASTER_NO_MEMORY: int32 = 5;

	export function sdfRasterRefusal(code: int32): AtlasError {
		if (code == SDF_RASTER_BAD_HANDLE) { return AtlasError.SdfBadHandle; }
		if (code == SDF_RASTER_WRONG_PAGE_KIND) { return AtlasError.SdfWrongPageKind; }
		if (code == SDF_RASTER_OUTSIDE_PAGE) { return AtlasError.SdfOutsidePage; }
		if (code == SDF_RASTER_BOX_MISMATCH) { return AtlasError.SdfBoxMismatch; }
		if (code == SDF_RASTER_NO_MEMORY) { return AtlasError.SdfNoMemory; }
		console.log(`void2d: the SDF rasterizer returned the unknown code ${code}`);
		unreachable;
	}

	export function sdfKey(face: int32, glyph: int32): GlyphKey {
		return {
			kind: PageKind.Sdf, face: face, glyph: glyph, sizePx: 0.0, variant: 0, outline: 0,
		};
	}

	export function acquireSdf(
		this atlas: GlyphAtlas,
		face: int32,
		glyph: int32,
	): Result<int32, AtlasError> {
		const packedKey: uint64 = sdfKey(face, glyph).packed();
		const hit = atlas.index.get(packedKey);
		if (hit !== null) {
			atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
			return Result.ok(hit);
		}
		const known = atlas.refused.get(packedKey);
		if (known !== null) { return Result.err(known); }
		const box = glyphSdfBox(face, glyph);
		if (box[4] != 0) { return Result.err(AtlasError.SdfCubicOutline); }
		const left: int32 = box[0];
		const top: int32 = box[1];
		const width: int32 = box[2] - left;
		const height: int32 = box[3] - top;
		let page: GlyphPage = NO_GLYPH_PAGE;
		let x: int32 = 0;
		let y: int32 = 0;
		if (width > 0 && height > 0) {
			const placed = try allocate(atlas, PageKind.Sdf, width, height);
			page = placed[0];
			x = placed[1];
			y = placed[2];
			const code: int32 = void2dGlyphSdfRasterize(face, glyph,
				atlas.pages[page as int32].handle as int32, x, y, width, height);
			if (code != 0) { return atlas.refuseKey(packedKey, sdfRasterRefusal(code)); }
			atlas.generations = atlas.generations + 1;
		}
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
}

when (voidSdfText && voidTextOutline) {
	import { void2dGlyphSdfOutlineRasterize } from "./glyph";
	import { glyphSdfOutlineBox } from "./glyphBoxes";

	export function acquireSdfOutline(
		this atlas: GlyphAtlas,
		face: int32,
		glyph: int32,
		lane: int32,
	): Result<int32, AtlasError> {
		if (lane < 1 || lane > OUTLINE_LANE_MAX) { return Result.err(AtlasError.OutlineTooWide); }
		const key: GlyphKey = { ...sdfKey(face, glyph), outline: lane };
		const packedKey: uint64 = key.packed();
		const hit = atlas.index.get(packedKey);
		if (hit !== null) {
			atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
			return Result.ok(hit);
		}
		const known = atlas.refused.get(packedKey);
		if (known !== null) { return Result.err(known); }
		const texels: float32 = (lane as float32) / SDF_OUTLINE_PER_TEXEL;
		const box = glyphSdfOutlineBox(face, glyph, texels);
		if (box[4] != 0) { return Result.err(AtlasError.SdfCubicOutline); }
		const left: int32 = box[0];
		const top: int32 = box[1];
		const width: int32 = box[2] - left;
		const height: int32 = box[3] - top;
		let page: GlyphPage = NO_GLYPH_PAGE;
		let x: int32 = 0;
		let y: int32 = 0;
		if (width > 0 && height > 0) {
			const placed = try allocate(atlas, PageKind.Sdf, width, height);
			page = placed[0];
			x = placed[1];
			y = placed[2];
			const code: int32 = void2dGlyphSdfOutlineRasterize(face, glyph, texels,
				atlas.pages[page as int32].handle as int32, x, y, width, height);
			if (code != 0) { return atlas.refuseKey(packedKey, sdfRasterRefusal(code)); }
			atlas.outlineRasterizations = atlas.outlineRasterizations + 1;
		}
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
}

when (voidColourEmoji) {
	import { void2dGlyphColourRasterize } from "./glyph";

	export function colourKey(face: int32, glyph: int32, sizePx: float32): GlyphKey {
		return {
			kind: PageKind.Rgba, face: face, glyph: glyph, sizePx: sizePx, variant: 0, outline: 0,
		};
	}

	function colourRasterRefusal(code: int32): AtlasError {
		return code == 5 ? AtlasError.ColourNoMemory : AtlasError.ColourRefused;
	}

	test "colour raster allocation errors stay distinct from permanent refusals" {
		assert colourRasterRefusal(5) == AtlasError.ColourNoMemory;
		assert transientRefusal(colourRasterRefusal(5));
		assert colourRasterRefusal(4) == AtlasError.ColourRefused;
		assert !transientRefusal(colourRasterRefusal(4));
		assert colourRasterRefusal(1) == AtlasError.ColourRefused;
	}

	export const COLOUR_BUCKET_LIMIT: float32 = 16384.0;

	export function colourBucket(sizePx: float32): float32 {
		if (!(sizePx > 1.0) || sizePx >= COLOUR_BUCKET_LIMIT) { return sizePx; }
		let rung: int32 = 1;
		while ((rung as float32) < sizePx) { rung = (rung * 5 + 3) / 4; }
		return rung as float32;
	}

	export function acquireColour(
		this atlas: GlyphAtlas,
		key: GlyphKey,
		width: int32,
		height: int32,
		left: int32,
		top: int32,
	): Result<int32, AtlasError> {
		const hit: boolean = atlas.cached(key);
		const index: int32 = try atlas.acquireBlank(key, width, height, left, top);
		if (hit || width <= 0 || height <= 0) { return Result.ok(index); }
		const t: GlyphTile = atlas.tiles[index];
		const code: int32 = void2dGlyphColourRasterize(key.face, key.glyph, key.sizePx,
			atlas.pages[t.page as int32].handle as int32, t.x, t.y, width, height);
		if (code != 0) {
			atlas.discard(index);
			return Result.err(colourRasterRefusal(code));
		}
		atlas.colourRasterizations = atlas.colourRasterizations + 1;
		return Result.ok(index);
	}
}
