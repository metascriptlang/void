import { void2dGlyphSdfOutlineRasterize } from "../glyph";
import { glyphSdfOutlineBox } from "../glyphBoxes";
import { GlyphKey, OUTLINE_LANE_MAX, SDF_OUTLINE_PER_TEXEL, packed } from "./acquire";
import { GlyphAtlas, GlyphPage, NO_GLYPH_PAGE, PageKind } from "./atlas";
import { AtlasError } from "./errors";
import { sdfKey, sdfRasterRefusal } from "./sdf";
import { allocate } from "./slots";
import { record, refuseKey } from "./tiles";

export function acquireSdfOutline(
	this atlas: GlyphAtlas,
	face: int32,
	glyph: int32,
	lane: int32,
): Result<int32, AtlasError> {
	if (lane < 1 || lane > OUTLINE_LANE_MAX) { return Result.err(AtlasError.OutlineTooWide); }
	const key: GlyphKey = { ...sdfKey(face, glyph), outline: lane };
	const packedKey: uint64 = key.packed();
	const hit = atlas.index.get(packedKey);
	if (hit !== null) {
		atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
		return Result.ok(hit);
	}
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const texels: float32 = (lane as float32) / SDF_OUTLINE_PER_TEXEL;
	const box = glyphSdfOutlineBox(face, glyph, texels);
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
		const code: int32 = void2dGlyphSdfOutlineRasterize(face, glyph, texels,
			atlas.pages[page as int32].handle as int32, x, y, width, height);
		if (code != 0) { return atlas.refuseKey(packedKey, sdfRasterRefusal(code)); }
		atlas.outlineRasterizations = atlas.outlineRasterizations + 1;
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
