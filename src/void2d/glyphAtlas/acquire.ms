import {
	COVERAGE_RASTER_BAD_HANDLE,
	COVERAGE_RASTER_BOX_MISMATCH,
	COVERAGE_RASTER_OUTSIDE_PAGE,
	COVERAGE_RASTER_WRONG_PAGE_KIND,
	void2dGlyphPageKindBuilt,
	void2dGlyphRasterize,
} from "../glyph";
import { glyphTileBox } from "../glyphBoxes";
import { GlyphAtlas, PageKind } from "./atlas";
import { AtlasError, unknownCode } from "./errors";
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
import { stopIn } from "../stop";

export const SUBPIXEL_VARIANTS: int32 = 4;

export struct PixelPlacement {
	whole: int32;
	variant: int32;
}

export function quantizeX(deviceX: float32): PixelPlacement {
	const variants: float32 = SUBPIXEL_VARIANTS as float32;
	const quarters: int32 = Math.floor(deviceX * variants + 0.5) as int32;
	const whole: int32 = Math.floor((quarters as float32) / variants) as int32;
	return { whole: whole, variant: quarters - whole * SUBPIXEL_VARIANTS };
}

export function snapBaseline(deviceY: float32): int32 {
	return Math.floor(deviceY + 0.5) as int32;
}

export const SIZE_QUANTA_MAX: int32 = 0xFFFFF;
export const OUTLINE_LANE_MAX: int32 = 255;
export const COVERAGE_OUTLINE_PER_PX: float32 = 4.0;
export const SDF_OUTLINE_PER_TEXEL: float32 = 8.0;

export struct GlyphKey {
	kind: PageKind;
	face: int32;
	glyph: int32;
	sizePx: float32;
	variant: int32;
	outline: int32;
}

export function sizeQuanta(this key: GlyphKey): int32 {
	const scaled: float32 = key.kind == PageKind.Mask ? key.sizePx : key.sizePx * 64.0;
	if (!(scaled < 2147483000.0)) { return 2147483647; }
	return Math.floor(scaled + 0.5) as int32;
}

function outlineFits(this key: GlyphKey): boolean {
	return key.outline >= 0 && key.outline <= OUTLINE_LANE_MAX;
}

function fitsWith(this key: GlyphKey, quanta: int32): boolean {
	return quanta >= 0 && quanta <= SIZE_QUANTA_MAX && key.outlineFits();
}

export function fitsKey(this key: GlyphKey): boolean {
	return key.fitsWith(key.sizeQuanta());
}

export function onlyOversize(this key: GlyphKey): boolean {
	return key.outlineFits() && key.sizeQuanta() > SIZE_QUANTA_MAX;
}

export function kindRefusal(this key: GlyphKey, kind: PageKind): AtlasError | null {
	if (key.kind != kind || void2dGlyphPageKindBuilt(kind as int32) == 0) {
		return AtlasError.KindNotBuilt;
	}
	if (key.variant != 0) { return AtlasError.VariantOutOfRange; }
	return null;
}

function packWith(this key: GlyphKey, quanta: int32): uint64 {
	return ((key.face as uint64) << 48) |
		((key.glyph as uint64) << 32) |
		((key.outline as uint64) << 24) |
		((quanta as uint64) << 4) |
		(((key.kind as int32) as uint64) << 2) |
		(key.variant as uint64);
}

export function packed(this key: GlyphKey): uint64 {
	const quanta: int32 = key.sizeQuanta();
	if (!key.fitsWith(quanta)) {
		stopIn("glyph atlas", `a key of size ${key.sizePx} px and outline lane ${key.outline} ` +
			`does not fit the packed key (size quanta 0..${SIZE_QUANTA_MAX}, ` +
			`lane 0..${OUTLINE_LANE_MAX})`);
	}
	return key.packWith(quanta);
}

export function cached(this atlas: GlyphAtlas, key: GlyphKey): boolean {
	if (!key.fitsKey()) { return false; }
	return atlas.index.get(key.packed()) !== null;
}

export function retained(this atlas: GlyphAtlas, packedKey: uint64): int32 | null {
	const hit = atlas.index.get(packedKey);
	if (hit === null) { return null; }
	atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
	return hit;
}

export function retainKey(this atlas: GlyphAtlas, packedKey: uint64): int32 {
	return atlas.retained(packedKey) ?? -1;
}

function coverageRasterRefusal(code: int32): AtlasError {
	return match (code) {
		COVERAGE_RASTER_BAD_HANDLE => AtlasError.CoverageBadHandle,
		COVERAGE_RASTER_WRONG_PAGE_KIND => AtlasError.CoverageWrongPageKind,
		COVERAGE_RASTER_OUTSIDE_PAGE => AtlasError.CoverageOutsidePage,
		COVERAGE_RASTER_BOX_MISMATCH => AtlasError.CoverageBoxMismatch,
		_ => unknownCode("coverage rasterizer", code),
	};
}

export function acquire(this atlas: GlyphAtlas, key: Borrow<GlyphKey>): Result<int32, AtlasError> {
	if (key.kind != PageKind.Coverage) { return Result.err(AtlasError.KindNotBuilt); }
	if (key.variant < 0 || key.variant >= SUBPIXEL_VARIANTS) {
		return Result.err(AtlasError.VariantOutOfRange);
	}
	if (key.outline != 0) { return Result.err(AtlasError.KindNotBuilt); }
	const quanta: int32 = key.sizeQuanta();
	if (!key.fitsWith(quanta)) {
		if (!key.onlyOversize()) { return Result.err(AtlasError.TooLarge); }
		const huge = glyphTileBox(key.face, key.glyph, key.sizePx, 0.0);
		if (hasArea(huge)) { return Result.err(AtlasError.TooLarge); }
		return Result.ok(atlas.retainEmpty());
	}
	const packedKey: uint64 = key.packWith(quanta);
	const held = atlas.retained(packedKey);
	if (held !== null) { return Result.ok(held); }
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const shift: float32 = (key.variant as float32) / (SUBPIXEL_VARIANTS as float32);
	const corners = glyphTileBox(key.face, key.glyph, key.sizePx, shift);
	const box: TileBox = boxOf(corners);
	const spot: TileSpot = try atlas.placeTile(PageKind.Coverage, box);
	if (box.inked()) {
		const code: int32 = void2dGlyphRasterize(
			key.face, key.glyph, key.sizePx, shift,
			atlas.pageHandle(spot.page) as int32, spot.x, spot.y, box.width, box.height,
		);
		if (code != 0) { return atlas.refuseKey(packedKey, coverageRasterRefusal(code)); }
	}
	atlas.rasterizations = atlas.rasterizations + 1;
	return Result.ok(atlas.record(packedKey, spot, box));
}
