import {
	SDF_BAD_HANDLE,
	SDF_BOX_MISMATCH,
	SDF_OUTSIDE_PAGE,
	SDF_WRONG_PAGE_KIND,
	void2dGlyphSdfRasterize,
} from "../glyph";
import { glyphSdfBox } from "../glyphBoxes";
import { GlyphKey, packed } from "./acquire";
import { GlyphAtlas, GlyphPage, NO_GLYPH_PAGE, PageKind } from "./atlas";
import { AtlasError, RASTER_NO_MEMORY, unknownCode } from "./errors";
import { allocate } from "./slots";
import { record, refuseKey } from "./tiles";

export function sdfRasterRefusal(code: int32): AtlasError {
	return match (code) {
		SDF_BAD_HANDLE => AtlasError.SdfBadHandle,
		SDF_WRONG_PAGE_KIND => AtlasError.SdfWrongPageKind,
		SDF_OUTSIDE_PAGE => AtlasError.SdfOutsidePage,
		SDF_BOX_MISMATCH => AtlasError.SdfBoxMismatch,
		RASTER_NO_MEMORY => AtlasError.SdfNoMemory,
		_ => unknownCode("SDF rasterizer", code),
	};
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
