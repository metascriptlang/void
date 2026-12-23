import { void2dGlyphSdfOutlineRasterize } from "../glyph";
import { glyphSdfOutlineBox } from "../glyphBoxes";
import {
	GlyphKey,
	OUTLINE_LANE_MAX,
	SDF_OUTLINE_PER_TEXEL,
	packed,
	retained,
} from "./acquire";
import { GlyphAtlas, PageKind } from "./atlas";
import { AtlasError } from "./errors";
import { pageHandle } from "./pages";
import { sdfKey, sdfRasterRefusal } from "./sdf";
import { placeTile } from "./slots";
import { TileBox, TileSpot, boxOf, inked, record, refuseKey } from "./tiles";

export function acquireSdfOutline(
	this atlas: GlyphAtlas,
	face: int32,
	glyph: int32,
	lane: int32,
): Result<int32, AtlasError> {
	if (lane < 1 || lane > OUTLINE_LANE_MAX) { return Result.err(AtlasError.OutlineTooWide); }
	const key: GlyphKey = { ...sdfKey(face, glyph), outline: lane };
	const packedKey: uint64 = key.packed();
	const held = atlas.retained(packedKey);
	if (held !== null) { return Result.ok(held); }
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const texels: float32 = (lane as float32) / SDF_OUTLINE_PER_TEXEL;
	const corners = glyphSdfOutlineBox(face, glyph, texels);
	if (corners[4] != 0) { return Result.err(AtlasError.SdfCubicOutline); }
	const box: TileBox = boxOf(corners);
	const spot: TileSpot = try atlas.placeTile(PageKind.Sdf, box);
	if (box.inked()) {
		const code: int32 = void2dGlyphSdfOutlineRasterize(
			face, glyph, texels,
			atlas.pageHandle(spot.page) as int32, spot.x, spot.y, box.width, box.height,
		);
		if (code != 0) { return atlas.refuseKey(packedKey, sdfRasterRefusal(code)); }
		atlas.outlineRasterizations = atlas.outlineRasterizations + 1;
	}
	return Result.ok(atlas.record(packedKey, spot, box));
}
