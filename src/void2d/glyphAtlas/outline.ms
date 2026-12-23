import {
	SDF_BAD_HANDLE,
	SDF_BOX_MISMATCH,
	SDF_OUTSIDE_PAGE,
	SDF_WRONG_PAGE_KIND,
	void2dGlyphOutlineRasterize,
} from "../glyph";
import { glyphOutlineBox } from "../glyphBoxes";
import {
	COVERAGE_OUTLINE_PER_PX,
	GlyphKey,
	SUBPIXEL_VARIANTS,
	fitsKey,
	onlyOversize,
	packed,
	retained,
} from "./acquire";
import { GlyphAtlas, PageKind } from "./atlas";
import { AtlasError, RASTER_NO_MEMORY, unknownCode } from "./errors";
import { pageHandle } from "./pages";
import { placeTile } from "./slots";
import {
	TileBox,
	TileSpot,
	boxOf,
	hasArea,
	inked,
	record,
	refuseKey,
	retainEmpty,
} from "./tiles";

function outlineRasterRefusal(code: int32): AtlasError {
	return match (code) {
		SDF_BAD_HANDLE => AtlasError.OutlineBadHandle,
		SDF_WRONG_PAGE_KIND => AtlasError.OutlineWrongPageKind,
		SDF_OUTSIDE_PAGE => AtlasError.OutlineOutsidePage,
		SDF_BOX_MISMATCH => AtlasError.OutlineBoxMismatch,
		RASTER_NO_MEMORY => AtlasError.OutlineNoMemory,
		_ => unknownCode("outline rasterizer", code),
	};
}

export function acquireOutline(this atlas: GlyphAtlas, key: GlyphKey): Result<int32, AtlasError> {
	if (key.kind != PageKind.Coverage || key.outline < 1) {
		return Result.err(AtlasError.KindNotBuilt);
	}
	if (key.variant < 0 || key.variant >= SUBPIXEL_VARIANTS) {
		return Result.err(AtlasError.VariantOutOfRange);
	}
	const widthPx: float32 = (key.outline as float32) / COVERAGE_OUTLINE_PER_PX;
	if (!key.fitsKey()) {
		if (!key.onlyOversize()) { return Result.err(AtlasError.TooLarge); }
		const huge = glyphOutlineBox(key.face, key.glyph, key.sizePx, 0.0, widthPx);
		if (huge[4] != 0) { return Result.err(AtlasError.OutlineFaceRefused); }
		if (hasArea(huge)) { return Result.err(AtlasError.TooLarge); }
		return Result.ok(atlas.retainEmpty());
	}
	const packedKey: uint64 = key.packed();
	const held = atlas.retained(packedKey);
	if (held !== null) { return Result.ok(held); }
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const shift: float32 = (key.variant as float32) / (SUBPIXEL_VARIANTS as float32);
	const corners = glyphOutlineBox(key.face, key.glyph, key.sizePx, shift, widthPx);
	if (corners[4] != 0) { return Result.err(AtlasError.OutlineFaceRefused); }
	const box: TileBox = boxOf(corners);
	const spot: TileSpot = try atlas.placeTile(PageKind.Coverage, box);
	if (box.inked()) {
		const code: int32 = void2dGlyphOutlineRasterize(
			key.face, key.glyph, key.sizePx, shift, widthPx,
			atlas.pageHandle(spot.page) as int32, spot.x, spot.y, box.width, box.height,
		);
		if (code != 0) { return atlas.refuseKey(packedKey, outlineRasterRefusal(code)); }
		atlas.outlineRasterizations = atlas.outlineRasterizations + 1;
	}
	atlas.rasterizations = atlas.rasterizations + 1;
	return Result.ok(atlas.record(packedKey, spot, box));
}
