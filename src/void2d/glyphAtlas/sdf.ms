import {
	SDF_BAD_HANDLE,
	SDF_BOX_MISMATCH,
	SDF_OUTSIDE_PAGE,
	SDF_WRONG_PAGE_KIND,
	void2dGlyphSdfRasterize,
} from "../glyph";
import { glyphSdfBox } from "../glyphBoxes";
import { GlyphKey, packed, retained } from "./acquire";
import { GlyphAtlas, PageKind } from "./atlas";
import { AtlasError, RASTER_NO_MEMORY, unknownCode } from "./errors";
import { pageHandle } from "./pages";
import { placeTile } from "./slots";
import { TileBox, TileSpot, boxOf, inked, record, refuseKey } from "./tiles";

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
		kind: PageKind.Sdf,
		face: face,
		glyph: glyph,
		sizePx: 0.0,
		variant: 0,
		outline: 0,
	};
}

export function acquireSdf(
	this atlas: GlyphAtlas,
	face: int32,
	glyph: int32,
): Result<int32, AtlasError> {
	const packedKey: uint64 = sdfKey(face, glyph).packed();
	const held = atlas.retained(packedKey);
	if (held !== null) { return Result.ok(held); }
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const corners = glyphSdfBox(face, glyph);
	if (corners[4] != 0) { return Result.err(AtlasError.SdfCubicOutline); }
	const box: TileBox = boxOf(corners);
	const spot: TileSpot = try atlas.placeTile(PageKind.Sdf, box);
	if (box.inked()) {
		const code: int32 = void2dGlyphSdfRasterize(
			face, glyph,
			atlas.pageHandle(spot.page) as int32, spot.x, spot.y, box.width, box.height,
		);
		if (code != 0) { return atlas.refuseKey(packedKey, sdfRasterRefusal(code)); }
		atlas.generations = atlas.generations + 1;
	}
	return Result.ok(atlas.record(packedKey, spot, box));
}
