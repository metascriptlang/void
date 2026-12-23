import { void2dGlyphRasterize } from "../glyph";
import { glyphTileBox } from "../glyphBoxes";
import { GlyphAtlas, GlyphPage, NO_GLYPH_PAGE, PageKind } from "./atlas";
import { AtlasError } from "./errors";
import { allocate } from "./slots";
import { record, refuseKey, retainEmpty } from "./tiles";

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

export const SIZE_QUANTA_MAX: int32 = 65535;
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

function quantaFit(key: GlyphKey, quanta: int32): boolean {
	return quanta >= 0 && quanta <= SIZE_QUANTA_MAX && key.outline >= 0 &&
		key.outline <= OUTLINE_LANE_MAX;
}

export function fitsKey(this key: GlyphKey): boolean {
	return quantaFit(key, key.sizeQuanta());
}

export function onlyOversize(key: GlyphKey): boolean {
	return key.outline >= 0 && key.outline <= OUTLINE_LANE_MAX &&
		key.sizeQuanta() > SIZE_QUANTA_MAX;
}

function packWith(key: GlyphKey, quanta: int32): uint64 {
	return ((key.face as uint64) << 48) |
		((key.glyph as uint64) << 32) |
		((key.outline as uint64) << 24) |
		((quanta as uint64) << 8) |
		(((key.kind as int32) as uint64) << 4) |
		(key.variant as uint64);
}

export function packed(this key: GlyphKey): uint64 {
	const quanta: int32 = key.sizeQuanta();
	if (!quantaFit(key, quanta)) {
		console.log(
			`void2d glyph atlas: a key of size ${key.sizePx} px and outline lane ${key.outline} ` +
			`does not fit the packed key (size quanta 0..${SIZE_QUANTA_MAX}, ` +
			`lane 0..${OUTLINE_LANE_MAX})`,
		);
		unreachable;
	}
	return packWith(key, quanta);
}

export function cached(this atlas: GlyphAtlas, key: GlyphKey): boolean {
	if (!key.fitsKey()) { return false; }
	return atlas.index.get(key.packed()) !== null;
}

export function retainKey(this atlas: GlyphAtlas, packedKey: uint64): int32 {
	const hit = atlas.index.get(packedKey);
	if (hit === null) { return -1; }
	atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
	return hit;
}

const COVERAGE_RASTER_BAD_HANDLE: int32 = 1;
const COVERAGE_RASTER_WRONG_PAGE_KIND: int32 = 2;
const COVERAGE_RASTER_OUTSIDE_PAGE: int32 = 3;
const COVERAGE_RASTER_BOX_MISMATCH: int32 = 4;

function coverageRasterRefusal(code: int32): AtlasError {
	if (code == COVERAGE_RASTER_BAD_HANDLE) { return AtlasError.CoverageBadHandle; }
	if (code == COVERAGE_RASTER_WRONG_PAGE_KIND) { return AtlasError.CoverageWrongPageKind; }
	if (code == COVERAGE_RASTER_OUTSIDE_PAGE) { return AtlasError.CoverageOutsidePage; }
	if (code == COVERAGE_RASTER_BOX_MISMATCH) { return AtlasError.CoverageBoxMismatch; }
	console.log(`void2d: the coverage rasterizer returned the unknown code ${code}`);
	unreachable;
}

export function acquire(this atlas: GlyphAtlas, key: Borrow<GlyphKey>): Result<int32, AtlasError> {
	if (key.kind != PageKind.Coverage) { return Result.err(AtlasError.KindNotBuilt); }
	if (key.variant < 0 || key.variant >= SUBPIXEL_VARIANTS) {
		return Result.err(AtlasError.VariantOutOfRange);
	}
	if (key.outline != 0) { return Result.err(AtlasError.KindNotBuilt); }
	const quanta: int32 = key.sizeQuanta();
	if (!quantaFit(key, quanta)) {
		if (!onlyOversize(key)) { return Result.err(AtlasError.TooLarge); }
		const huge = glyphTileBox(key.face, key.glyph, key.sizePx, 0.0);
		if (huge[2] > huge[0] && huge[3] > huge[1]) { return Result.err(AtlasError.TooLarge); }
		return Result.ok(atlas.retainEmpty());
	}
	const packedKey: uint64 = packWith(key, quanta);
	const hit = atlas.index.get(packedKey);
	if (hit !== null) {
		atlas.tiles[hit].refs = atlas.tiles[hit].refs + 1;
		return Result.ok(hit);
	}
	const known = atlas.refused.get(packedKey);
	if (known !== null) { return Result.err(known); }
	const shift: float32 = (key.variant as float32) / (SUBPIXEL_VARIANTS as float32);
	const box = glyphTileBox(key.face, key.glyph, key.sizePx, shift);
	const left: int32 = box[0];
	const top: int32 = box[1];
	const width: int32 = box[2] - left;
	const height: int32 = box[3] - top;
	let page: GlyphPage = NO_GLYPH_PAGE;
	let x: int32 = 0;
	let y: int32 = 0;
	if (width > 0 && height > 0) {
		const placed = try allocate(atlas, key.kind, width, height);
		page = placed[0];
		x = placed[1];
		y = placed[2];
		const code: int32 = void2dGlyphRasterize(key.face, key.glyph, key.sizePx, shift,
			atlas.pages[page as int32].handle as int32, x, y, width, height);
		if (code != 0) { return atlas.refuseKey(packedKey, coverageRasterRefusal(code)); }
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
