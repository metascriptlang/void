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
	void2dGlyphPageHeight,
	void2dGlyphPageBytes, void2dGlyphPageTakeUpload, void2dGlyphPageUploadBox, void2dGlyphPageUsedRows,
	void2dGlyphPagesMarkDirty,
} from "../glyph";
import { fail } from "./command";
import { RGBA8 } from "./deviceResources";
import { ImageId, ImageViewId, NO_IMAGE, NO_VIEW } from "../../gpu/handles";

const R8: int32 = PixelFormat.R8 as int32;
const pageImg: ImageId[] = new Array<ImageId>(MAX_GLYPH_PAGES);
const pageView: ImageViewId[] = new Array<ImageViewId>(MAX_GLYPH_PAGES);
const pageGen: uint32[] = zeroWords(MAX_GLYPH_PAGES);
// How many of an image's rows were written; the rest hold whatever the device left there.
const pageRows: uint32[] = zeroWords(MAX_GLYPH_PAGES);
let atlasMade: int32 = 0;
let glyphUploads: int32 = 0;
let glyphUploadBytes: int32 = 0;

export function void2dAtlasImagesAlive(): int32 { return atlasMade; }
export function void2dGlyphUploadCount(): int32 { return glyphUploads; }
export function void2dGlyphUploadBytes(): int32 { return glyphUploadBytes; }

function dropReleasedPageImage(page: int32): void {
	if (pageImg[page] == NO_IMAGE || pageGen[page] == void2dGlyphPageGeneration(page)) { return; }
	if (state.pages[page].image == pageImg[page]) { state.pages[page].image = NO_IMAGE; }
	doorDestroyView(pageView[page]);
	doorDestroyImage(pageImg[page]);
	pageImg[page] = NO_IMAGE;
	pageView[page] = NO_VIEW;
}

export function void2dGlyphPageView(page: int32): ImageViewId {
	if (page < 0 || page >= MAX_GLYPH_PAGES || doorValid() == 0) { return NO_VIEW; }
	dropReleasedPageImage(page);
	if (pageImg[page] == NO_IMAGE) {
		const pageGeneration: uint32 = void2dGlyphPageGeneration(page);
		if (pageGeneration == 0) { return NO_VIEW; }
		const size: int32 = void2dGlyphPageSize(page);
		if (size <= 0) { return NO_VIEW; }
		const kind: int32 = void2dGlyphPageKind(page);
		if (kind != PAGE_COVERAGE && kind != PAGE_SDF && kind != PAGE_RGBA && kind != PAGE_MASK) {
			console.error(`void2d: no image format for glyph page ${page} of kind ${kind}`);
			return NO_VIEW;
		}
		pageImg[page] = doorMakeTexture(
			size, void2dGlyphPageHeight(page), kind == PAGE_RGBA ? RGBA8 : R8, [],
		);
		pageView[page] = doorMakeTextureView(pageImg[page]);
		pageGen[page] = pageGeneration;
		pageRows[page] = 0;
		state.pages[page].image = pageImg[page];
		atlasMade++;
	}
	return pageView[page];
}

function glyphPageViewKind(view: ImageViewId): int32 {
	if (view == NO_VIEW) { return -1; }
	for (let i: int32 = 0; i < MAX_GLYPH_PAGES; i++) {
		if (pageView[i] == view) {
			const kind: int32 = void2dGlyphPageKind(i);
			return kind < 0 ? -2 : kind;
		}
	}
	return -1;
}

export function glyphPageViewMode(view: ImageViewId): float32 {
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

// The part of a page its image lacks: what changed, and every row not written before down to the
// one under the last glyph, whole, so a glyph's edge never samples a texel nobody wrote.
function uploadBox(page: int32, size: int32, height: int32): Vec<int32> {
	const box: Vec<int32> = void2dGlyphPageUploadBox(page);
	const written: int32 = pageRows[page] as int32;
	if (box[3] <= written) { return box; }
	const rows: int32 = Math.min(height, Math.max(written, void2dGlyphPageUsedRows(page) + 1));
	pageRows[page] = rows as uint32;
	return [0, Math.min(box[1], written), size, rows];
}

export function uploadGlyphPages(): void {
	const count: int32 = void2dGlyphPageCount();
	for (let page: int32 = 0; page < count && page < MAX_GLYPH_PAGES; page++) {
		dropReleasedPageImage(page);
		if (pageImg[page] == NO_IMAGE || void2dGlyphPageTakeUpload(page) == 0) { continue; }
		let bytes: int32 = void2dGlyphPageBytes(page);
		const size: int32 = void2dGlyphPageSize(page);
		const height: int32 = void2dGlyphPageHeight(page);
		const box: Vec<int32> = uploadBox(page, size, height);
		const w: int32 = box[2] - box[0];
		const h: int32 = box[3] - box[1];
		const texels: uint8[] = state.pages[page].texels;
		if (w >= size && h >= height) {
			doorUpdateTexture(pageImg[page], texels[0..bytes]);
		} else {
			const bytesPerPixel: int32 = bytes / (size * height);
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
		pageImg[i] = NO_IMAGE;
		pageView[i] = NO_VIEW;
	}
	for (const page of state.pages) { page.image = NO_IMAGE; }
	atlasMade = 0;
	void2dGlyphPagesMarkDirty();
}
