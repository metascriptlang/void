import {
	BLIT_BAD_HANDLE,
	BLIT_OK,
	BLIT_OUTSIDE_PAGE,
	BLIT_WRONG_PAGE_KIND,
	GlyphPage,
	PAGE_COVERAGE,
	PAGE_MASK,
	PAGE_RGBA,
	state,
} from "../state";
import { holdsBox, holdsKind, markDirtyBox, pageKindName, validPage } from "./table";

export function void2dGlyphPageTexel(page: int32, x: int32, y: int32): int32 {
	if (!validPage(page)) {
		return -1;
	}
	const p = state.pages[page];
	if (x < 0 || y < 0 || x >= p.size || y >= p.height) {
		return -1;
	}
	if (p.kind == PAGE_RGBA) {
		console.error(
			`void2d: page ${page} is Rgba, its texels are read with PageTexelRgba`,
		);
		return -1;
	}
	const at: int32 = y * p.size + x;
	return at < (p.texels.length as int32) ? p.texels[at] as int32 : 0;
}

when (voidColourEmoji) {
	export function rgbaTexelAt(p: GlyphPage, x: int32, y: int32): uint32 {
		const t: int32 = (y * p.size + x) * 4;
		return (
			(p.texels[t] as uint32) |
			((p.texels[t + 1] as uint32) << 8) |
			((p.texels[t + 2] as uint32) << 16) |
			((p.texels[t + 3] as uint32) << 24)
		);
	}

	export function writeRgbaTile(
		p: GlyphPage,
		x: int32,
		y: int32,
		w: int32,
		h: int32,
		texels: Readonly<Span<uint32>>,
		stride: int32,
	): void {
		for (let row: int32 = 0; row < h; row++) {
			for (let col: int32 = 0; col < w; col++) {
				const value: uint32 = texels[row * stride + col];
				const t: int32 = ((y + row) * p.size + x + col) * 4;
				p.texels[t] = (value & 0xFF) as uint8;
				p.texels[t + 1] = ((value >> 8) & 0xFF) as uint8;
				p.texels[t + 2] = ((value >> 16) & 0xFF) as uint8;
				p.texels[t + 3] = ((value >> 24) & 0xFF) as uint8;
			}
		}
		markDirtyBox(p, x, y, w, h);
	}

	export function void2dGlyphPageTexelRgba(
		page: int32,
		x: int32,
		y: int32,
	): uint32 {
		if (!validPage(page)) {
			return 0;
		}
		const p = state.pages[page];
		if (p.kind != PAGE_RGBA) {
			console.error(
				`void2d: page ${page} is ${pageKindName(p.kind)}, not Rgba`,
			);
			return 0;
		}
		if (x < 0 || y < 0 || x >= p.size || y >= p.height) {
			return 0;
		}
		if ((y + 1) * p.size * 4 > (p.texels.length as int32)) {
			return 0;
		}
		return rgbaTexelAt(p, x, y);
	}

	export function void2dGlyphPageBlitRgba(
		page: int32,
		x: int32,
		y: int32,
		w: int32,
		h: int32,
		texels: Readonly<Span<uint32>>,
		stride: int32,
	): int32 {
		if (
			!validPage(page) ||
			w <= 0 ||
			h <= 0 ||
			stride < w ||
			(texels.length as int64) <
				((h - 1) as int64) * (stride as int64) + (w as int64)
		) {
			return BLIT_BAD_HANDLE;
		}
		const p = state.pages[page];
		if (!p.holdsKind(PAGE_RGBA, "an", "Rgba")) {
			return BLIT_WRONG_PAGE_KIND;
		}
		if (!p.holdsBox("Rgba", x, y, w, h)) {
			return BLIT_OUTSIDE_PAGE;
		}
		writeRgbaTile(p, x, y, w, h, texels, stride);
		return BLIT_OK;
	}
}

export function void2dGlyphPageBlitMask(
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
	alpha: Readonly<Span<uint8>>,
	stride: int32,
): int32 {
	if (
		!validPage(page) ||
		w <= 0 ||
		h <= 0 ||
		stride < w ||
		(alpha.length as int64) <
			((h - 1) as int64) * (stride as int64) + (w as int64)
	) {
		return BLIT_BAD_HANDLE;
	}
	const p = state.pages[page];
	if (p.kind != PAGE_COVERAGE && !p.holdsKind(PAGE_MASK, "a", "mask")) {
		return BLIT_WRONG_PAGE_KIND;
	}
	if (!p.holdsBox("mask", x, y, w, h)) {
		return BLIT_OUTSIDE_PAGE;
	}
	for (let row: int32 = 0; row < h; row++) {
		for (let col: int32 = 0; col < w; col++) {
			p.texels[(y + row) * p.size + x + col] = alpha[row * stride + col];
		}
	}
	markDirtyBox(p, x, y, w, h);
	return BLIT_OK;
}
