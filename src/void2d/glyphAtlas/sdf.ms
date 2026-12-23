import { void2dGlyphSdfRasterize } from "../glyph";
import { glyphSdfBox } from "../glyphBoxes";
import { GlyphKey, packed } from "./acquire";
import { GlyphAtlas, GlyphPage, NO_GLYPH_PAGE, PageKind } from "./atlas";
import { AtlasError } from "./errors";
import { allocate } from "./slots";
import { record, refuseKey } from "./tiles";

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
