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
} from "./acquire";
import { GlyphAtlas, GlyphPage, NO_GLYPH_PAGE, PageKind } from "./atlas";
import { AtlasError, RASTER_NO_MEMORY, unknownCode } from "./errors";
import { allocate } from "./slots";
import { record, refuseKey, retainEmpty } from "./tiles";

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
