import {
	GlyphPage,
	MAX_GLYPH_PAGES,
	PAGE_COVERAGE,
	PAGE_MASK,
	PAGE_RGBA,
	PAGE_SDF,
	state,
} from "../state";
import { ImageId, NO_IMAGE } from "../../../gpu/handles";

function releasedPage(page: int32): boolean {
	console.error(`void2d: glyph page ${page} was released`);
	return false;
}

export function markDirtyBox(
	p: GlyphPage,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): void {
	p.usedRows = Math.max(p.usedRows, y + h);
	growDirtyBox(p, x, y, w, h);
}

function growDirtyBox(p: GlyphPage, x: int32, y: int32, w: int32, h: int32): void {
	if (!p.dirty) {
		p.dirtyBox[0] = x;
		p.dirtyBox[1] = y;
		p.dirtyBox[2] = x + w;
		p.dirtyBox[3] = y + h;
		p.dirty = true;
		return;
	}
	if (x < p.dirtyBox[0]) {
		p.dirtyBox[0] = x;
	}
	if (y < p.dirtyBox[1]) {
		p.dirtyBox[1] = y;
	}
	if (x + w > p.dirtyBox[2]) {
		p.dirtyBox[2] = x + w;
	}
	if (y + h > p.dirtyBox[3]) {
		p.dirtyBox[3] = y + h;
	}
}

function markDirtyWhole(p: GlyphPage): void {
	p.dirty = false;
	growDirtyBox(p, 0, 0, p.size, p.height);
}

function hasSlot(page: int32): boolean {
	return page >= 0 && page < (state.pages.length as int32);
}

export function validPage(page: int32): boolean {
	return hasSlot(page) && (state.pages[page].live || releasedPage(page));
}

export function pageKindName(kind: int32): string {
	return match (kind) {
		PAGE_COVERAGE => "Coverage",
		PAGE_SDF => "Sdf",
		PAGE_RGBA => "Rgba",
		PAGE_MASK => "Mask",
		_ => "unknown",
	};
}

function pageKindBuilt(kind: int32): boolean {
	when (voidSdfText) {
		if (kind == PAGE_SDF) {
			return true;
		}
	}
	when (voidColourEmoji || emcc || js) {
		if (kind == PAGE_RGBA) {
			return true;
		}
	}
	when (voidSvg) {
		if (kind == PAGE_MASK) {
			return true;
		}
	}
	return kind == PAGE_COVERAGE;
}

export function void2dGlyphPageKindBuilt(kind: int32): int32 {
	return pageKindBuilt(kind) ? 1 : 0;
}

const FIRST_ROWS: int32 = 256;

// A page keeps its rows from the top down to the last one a tile was asked for, and one under it.
function holdRows(p: GlyphPage, bottom: int32): void {
	const stride: int32 = p.size * texelBytes(p.kind);
	let rows: int32 = (p.texels.length as int32) / stride;
	const want: int32 = Math.min(bottom + 1, p.height);
	if (want <= rows) { return; }
	while (rows < want) { rows = Math.max(rows * 2, FIRST_ROWS); }
	p.texels.length = Math.min(rows, p.height) * stride;
}

function texelBytes(kind: int32): int32 {
	return kind == PAGE_RGBA ? 4 : 1;
}

function pageByteCount(p: GlyphPage): int32 {
	return p.size * p.height * texelBytes(p.kind);
}

export function void2dGlyphPageCreate(
	size: int32,
	kind: int32,
	height: int32 = size,
): int32 {
	if (size <= 0 || height <= 0) {
		return -1;
	}
	if (!pageKindBuilt(kind)) {
		console.error(
			`void2d: glyph page kind ${pageKindName(kind)} (${kind}) is not built`,
		);
		return -1;
	}
	let slot: int32 = 0;
	while (slot < (state.pages.length as int32) && state.pages[slot].live) {
		slot++;
	}
	if (slot >= MAX_GLYPH_PAGES) {
		console.error(
			`void2d: glyph page ${slot} refused, the renderer binds at most ${MAX_GLYPH_PAGES}`,
		);
		return -1;
	}
	if (slot == (state.pages.length as int32)) {
		state.pages.push(new GlyphPage());
	}
	const p = state.pages[slot];
	p.size = size;
	p.height = height;
	p.kind = kind;
	p.texels = [];
	holdRows(p, 0);
	p.usedRows = 0;
	markDirtyWhole(p);
	p.live = true;
	p.image = NO_IMAGE;
	state.pageGenerations++;
	p.generation = state.pageGenerations;
	return slot;
}

export function void2dGlyphPageImage(page: int32): ImageId {
	return validPage(page) ? state.pages[page].image : NO_IMAGE;
}

export function void2dGlyphPageRelease(page: int32): int32 {
	if (!validPage(page)) {
		console.error(
			`void2d: glyph page ${page} cannot be released, it is not live`,
		);
		return -1;
	}
	const p = state.pages[page];
	p.texels = [];
	p.live = false;
	return 0;
}

export function void2dGlyphPageGeneration(page: int32): uint32 {
	return hasSlot(page) && state.pages[page].live ? state.pages[page].generation : 0;
}

export function void2dGlyphPageLiveCount(): int32 {
	let live: int32 = 0;
	for (const p of state.pages) {
		if (p.live) {
			live++;
		}
	}
	return live;
}

export function void2dGlyphPageCount(): int32 {
	return state.pages.length as int32;
}

export function void2dGlyphPageKind(page: int32): int32 {
	return validPage(page) ? state.pages[page].kind : -1;
}

export function void2dGlyphPageSize(page: int32): int32 {
	return validPage(page) ? state.pages[page].size : 0;
}

export function void2dGlyphPageHeight(page: int32): int32 {
	return validPage(page) ? state.pages[page].height : 0;
}

export function void2dGlyphPageUsedRows(page: int32): int32 {
	return validPage(page) ? state.pages[page].usedRows : 0;
}

export function void2dGlyphPageBytes(page: int32): int32 {
	return validPage(page) ? pageByteCount(state.pages[page]) : 0;
}

export function void2dGlyphPageClear(page: int32): void {
	if (!validPage(page)) {
		return;
	}
	const p = state.pages[page];
	p.texels.fill(0);
	p.usedRows = 0;
	markDirtyWhole(p);
}

export function void2dGlyphPageClearBox(
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): void {
	if (!validPage(page)) {
		return;
	}
	const p = state.pages[page];
	if (w <= 0 || h <= 0 || tileOutside(p, x, y, w, h)) {
		console.error(`void2d: a ${w}x${h} clear at ${x},${y} is outside glyph page ${page}`);
		unreachable;
	}
	holdRows(p, y + h);
	const bytes: int32 = texelBytes(p.kind);
	for (let row: int32 = y; row < y + h; row++) {
		const start: int32 = (row * p.size + x) * bytes;
		p.texels[start .. start + w * bytes].fill(0);
	}
	markDirtyBox(p, x, y, w, h);
}

export function tileOutside(
	p: GlyphPage,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): boolean {
	return x < 0 || y < 0 || x + w > p.size || y + h > p.height;
}

export function holdsKind(
	this p: GlyphPage,
	kind: int32,
	article: string,
	tile: string,
): boolean {
	if (p.kind == kind) {
		return true;
	}
	console.error(
		`void2d: ${article} ${tile} tile was aimed at a ${pageKindName(p.kind)} page`,
	);
	return false;
}

export function holdsBox(
	this p: GlyphPage,
	tile: string,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): boolean {
	if (!tileOutside(p, x, y, w, h)) {
		holdRows(p, y + h);
		return true;
	}
	console.error(
		`void2d: ${tile} tile ${w}x${h} at (${x},${y}) falls outside its ${p.size}x${p.height} page`,
	);
	return false;
}

export function void2dGlyphPageTakeUpload(page: int32): int32 {
	if (!validPage(page)) {
		return 0;
	}
	const p = state.pages[page];
	if (!p.dirty) {
		return 0;
	}
	for (let k: int32 = 0; k < 4; k++) {
		p.takenBox[k] = p.dirtyBox[k];
	}
	p.dirty = false;
	return 1;
}

export function void2dGlyphPageUploadBox(page: int32): Vec<int32> {
	const taken = state.pages[page].takenBox;
	return [taken[0], taken[1], taken[2], taken[3]];
}

export function void2dGlyphPagesMarkDirty(): void {
	for (const p of state.pages) {
		if (p.live) {
			markDirtyWhole(p);
		}
	}
}
