import {
	PixelFormat, doorValid, doorMakeTexture, doorMakeTextureView, doorDestroyView, doorDestroyImage,
	doorUpdateTexture, doorUpdateTextureRect,
} from "../../gpu/doorGpu.ms";
import { zeroWords } from "../zeros";
import {
	MAX_GLYPH_PAGES, PAGE_COVERAGE, PAGE_SDF, PAGE_RGBA, PAGE_MASK, state,
} from "../glyph/state";
import {
	void2dGlyphPageCount, void2dGlyphPageGeneration, void2dGlyphPageKind, void2dGlyphPageSize,
	void2dGlyphPageBytes, void2dGlyphPageTakeUpload, void2dGlyphPageUploadBox,
	void2dGlyphPagesMarkDirty,
} from "../glyph";
import { fail } from "./command";
import { RGBA8 } from "./deviceResources";

const R8: int32 = PixelFormat.R8 as int32;
const pageImg: uint32[] = zeroWords(MAX_GLYPH_PAGES);
const pageView: uint32[] = zeroWords(MAX_GLYPH_PAGES);
const pageGen: uint32[] = zeroWords(MAX_GLYPH_PAGES);
let atlasMade: int32 = 0;
let glyphUploads: int32 = 0;
let glyphUploadBytes: int32 = 0;

export function void2dAtlasImagesAlive(): int32 { return atlasMade; }
export function void2dGlyphUploadCount(): int32 { return glyphUploads; }
export function void2dGlyphUploadBytes(): int32 { return glyphUploadBytes; }

function dropReleasedPageImage(page: int32): void {
	if (pageImg[page] == 0 || pageGen[page] == void2dGlyphPageGeneration(page)) { return; }
	if (state.pages[page].image == pageImg[page]) { state.pages[page].image = 0; }
	doorDestroyView(pageView[page]);
	doorDestroyImage(pageImg[page]);
	pageImg[page] = 0;
	pageView[page] = 0;
}

export function void2dGlyphPageView(page: int32): uint32 {
	if (page < 0 || page >= MAX_GLYPH_PAGES || doorValid() == 0) { return 0; }
	dropReleasedPageImage(page);
	if (pageImg[page] == 0) {
		const pageGeneration: uint32 = void2dGlyphPageGeneration(page);
		if (pageGeneration == 0) { return 0; }
		const size: int32 = void2dGlyphPageSize(page);
		if (size <= 0) { return 0; }
		const kind: int32 = void2dGlyphPageKind(page);
		if (kind != PAGE_COVERAGE && kind != PAGE_SDF && kind != PAGE_RGBA && kind != PAGE_MASK) {
			console.error(`void2d: no image format for glyph page ${page} of kind ${kind}`);
			return 0;
		}
		pageImg[page] = doorMakeTexture(size, size, kind == PAGE_RGBA ? RGBA8 : R8, []);
		pageView[page] = doorMakeTextureView(pageImg[page]);
		pageGen[page] = pageGeneration;
		state.pages[page].image = pageImg[page];
		atlasMade++;
	}
	return pageView[page];
}

function glyphPageViewKind(view: uint32): int32 {
	if (view == 0) { return -1; }
	for (let i: int32 = 0; i < MAX_GLYPH_PAGES; i++) {
		if (pageView[i] == view) {
			const kind: int32 = void2dGlyphPageKind(i);
			return kind < 0 ? -2 : kind;
		}
	}
	return -1;
}

export function glyphPageViewMode(view: uint32): float32 {
	const kind: int32 = glyphPageViewKind(view);
	if (kind == -1) { return 0.0; }
	if (kind == PAGE_COVERAGE) { return 1.0; }
	if (kind == PAGE_SDF) { return 2.0; }
	if (kind == PAGE_MASK) { return 1.0; }
	if (kind == PAGE_RGBA) { return 0.0; }
	fail(`void2d: glyph page view ${view} of kind ${kind} has no shader mode`);
}

export function startPageUploads(): void {
	glyphUploads = 0;
	glyphUploadBytes = 0;
}

export function uploadGlyphPages(): void {
	const count: int32 = void2dGlyphPageCount();
	for (let page: int32 = 0; page < count && page < MAX_GLYPH_PAGES; page++) {
		dropReleasedPageImage(page);
		if (pageImg[page] == 0 || void2dGlyphPageTakeUpload(page) == 0) { continue; }
		let bytes: int32 = void2dGlyphPageBytes(page);
		const size: int32 = void2dGlyphPageSize(page);
		const box: Vec<int32> = void2dGlyphPageUploadBox(page);
		const w: int32 = box[2] - box[0];
		const h: int32 = box[3] - box[1];
		const texels: uint8[] = state.pages[page].texels;
		if (w >= size && h >= size) {
			doorUpdateTexture(pageImg[page], texels[0..bytes]);
		} else {
			const bytesPerPixel: int32 = bytes / (size * size);
			const stride: int32 = size * bytesPerPixel;
			const first: int32 = box[1] * stride + box[0] * bytesPerPixel;
			bytes = (h - 1) * stride + w * bytesPerPixel;
			doorUpdateTextureRect(
				pageImg[page], box[0], box[1], w, h, stride, texels[first..first + bytes],
			);
		}
		glyphUploads++;
		glyphUploadBytes += bytes;
	}
}

export function forgetPageImages(): void {
	for (let i: int32 = 0; i < MAX_GLYPH_PAGES; i++) {
		pageImg[i] = 0;
		pageView[i] = 0;
	}
	for (const page of state.pages) { page.image = 0; }
	atlasMade = 0;
	void2dGlyphPagesMarkDirty();
}
