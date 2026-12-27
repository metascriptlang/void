import {
	GLYPH_PAGE_SIZE,
	GlyphAtlas,
	GlyphPage,
	GlyphPageHandle,
	PageKind,
} from "../glyphAtlas";
import { advanceShapeFrame } from "../textLayout";
import { hasDevice, longestTextureSide } from "../../gpu/feature";

const MAX_GLYPH_PAGES: int32 = 16;

export const glyphAtlas: GlyphAtlas = GlyphAtlas.create(GLYPH_PAGE_SIZE, MAX_GLYPH_PAGES);

let refusedGlyphs: int32 = 0;
let refusalReports: int32 = 0;

export function firstGlyphPageHandle(): GlyphPageHandle {
	return glyphAtlas.ensurePage();
}

export function glyphPageHandle(page: GlyphPage): GlyphPageHandle {
	return glyphAtlas.pageHandle(page);
}

export function glyphPageKind(page: GlyphPage): PageKind {
	return glyphAtlas.pageKind(page);
}

export function beginGlyphFrame(frame: int32): void {
	if (hasDevice()) { glyphAtlas.longestSide = longestTextureSide(); }
	glyphAtlas.beginFrame(frame);
	advanceShapeFrame(frame);
}

export function markGlyphPageDrawn(page: GlyphPage): void {
	glyphAtlas.markDrawn(page);
}

export function glyphRasterizations(): int32 {
	return glyphAtlas.rasterizations;
}

export function glyphRefusals(): int32 {
	return refusedGlyphs;
}

export function glyphRefusalReports(): int32 {
	return refusalReports;
}

export function countRefusedGlyphs(count: int32): void {
	refusedGlyphs = refusedGlyphs + count;
}

export function countRefusalReport(): void {
	refusalReports = refusalReports + 1;
}
