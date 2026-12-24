import {
	AtlasError,
	GlyphAtlas,
	GlyphTile,
	GLYPH_GUTTER,
	NO_GLYPH_PAGE,
	maskKey,
} from "./glyphAtlas";
import { PlacedGlyph, glyphAtlas, isPixelExact, uvRect } from "./labelText";
import { PICTURE_SETTLED_FRAMES } from "./pictureMask";
import { NO_RUN } from "./textLayout";
import { Transform2D } from "./types";
import {
	SvgMaskError,
	SvgMaskRefusal,
	SvgMaskSource,
	svgMaskParse,
	svgMaskRasterize,
} from "./svgMask";
import { stopIn } from "./stop";

export type IconId = distinct int32;
@delegate export function `==`(this a: IconId, b: IconId): boolean;
export const NO_ICON_PLACEMENT: int32 = -1;
export const MAX_ICONS: int32 = 65535;
export const ICON_SUPERSAMPLE: int32 = 2;

const ICON_SIZE_NOISE: float32 = 0.001;

struct IconEntry {
	source: SvgMaskSource;
	held: int32;
}

struct IconPlacement {
	icon: IconId;
	tile: int32;
	maskWidth: int32;
	maskHeight: int32;
	refusal: string;
	deviceW: float32;
	deviceH: float32;
	drawnFrame: int32;
	stillFrames: int32;
}

export struct PlacedIcon {
	drawn: boolean;
	refused: boolean;
	settling: boolean;
	exact: boolean;
	glyph: PlacedGlyph;
}

let icons: Vec<IconEntry> = [];
let placements: Vec<IconPlacement> = [];
let freePlacements: Vec<int32> = [];
let refusedIcons: int32 = 0;
let reportedIcons: int32 = 0;
let rasterizedIcons: int32 = 0;

const hidden: PlacedGlyph = {
	tile: -1, page: NO_GLYPH_PAGE, x: 0.0, y: 0.0, w: 0.0, h: 0.0,
	u0: 0.0, v0: 0.0, u1: 0.0, v1: 0.0, run: NO_RUN,
};

export function registerIcon(source: string): Result<IconId, SvgMaskRefusal> {
	if ((icons.length as int32) >= MAX_ICONS) {
		return Result.err({
			error: SvgMaskError.TooLarge,
			what: `the icon table holds ${MAX_ICONS} icons and ids are not reused`,
		});
	}
	const parsed = try svgMaskParse(source);
	icons.push({ source: parsed, held: 0 });
	return Result.ok(((icons.length as int32) - 1) as IconId);
}

function stopOnUnknownIcon(call: string, icon: IconId): void {
	stopIn("icon", `${call}: icon ${icon as int32} is not registered`);
}

export function requireIcon(icon: IconId, call: string): void {
	const id: int32 = icon as int32;
	if (id < 0 || id >= (icons.length as int32)) { stopOnUnknownIcon(call, icon); }
}

export function iconWidth(icon: IconId): float32 {
	requireIcon(icon, "iconWidth");
	return icons[icon as int32].source.width;
}

export function iconHeight(icon: IconId): float32 {
	requireIcon(icon, "iconHeight");
	return icons[icon as int32].source.height;
}

export function iconHolds(icon: IconId): int32 {
	requireIcon(icon, "iconHolds");
	return icons[icon as int32].held;
}

export function iconRefusals(): int32 { return refusedIcons; }

export function iconRefusalReports(): int32 { return reportedIcons; }

export function iconRasterizations(): int32 { return rasterizedIcons; }

const ICON_SIDE_MAX: float32 = 1048576.0;

export function maskSide(deviceLength: float32): int32 {
	if (!(deviceLength > ICON_SIZE_NOISE)) { return 0; }
	if (deviceLength >= ICON_SIDE_MAX) { return (ICON_SIDE_MAX as int32) * ICON_SUPERSAMPLE; }
	return (Math.ceil((deviceLength - ICON_SIZE_NOISE) as float64) as int32) * ICON_SUPERSAMPLE;
}

export function acquireIconMask(
	atlas: GlyphAtlas,
	icon: IconId,
	maskWidth: int32,
	maskHeight: int32,
): Result<int32, string> {
	requireIcon(icon, "acquireIconMask");
	const key = maskKey(icon as int32, maskWidth, maskHeight);
	const held: int32 = atlas.retainMask(key);
	if (held >= 0) { return Result.ok(held); }
	const room: int32 = atlas.pageSize - GLYPH_GUTTER;
	if (maskWidth < 1 || maskHeight < 1 || maskWidth > room || maskHeight > room) {
		return Result.err(
			`${AtlasError.TooLarge.toString()}: a ${maskWidth}x${maskHeight} mask does not fit ` +
			`a ${atlas.pageSize} page`,
		);
	}
	const tile = atlas.reserveMask(key, maskWidth, maskHeight);
	if (!tile.ok) { return Result.err(tile.error.toString()); }
	rasterizedIcons += 1;
	const drawn = svgMaskRasterize(icons[icon as int32].source, maskWidth, maskHeight);
	if (!drawn.ok) {
		atlas.discard(tile.value);
		return Result.err(`${drawn.error.error.toString()}: ${drawn.error.what}`);
	}
	const filled = atlas.fillMask(tile.value, drawn.value);
	if (!filled.ok) {
		atlas.discard(tile.value);
		return Result.err(filled.error.toString());
	}
	return Result.ok(tile.value);
}

export function allocateIconPlacement(icon: IconId): int32 {
	requireIcon(icon, "scene.icon");
	const row: IconPlacement = {
		icon, tile: -1, maskWidth: 0, maskHeight: 0, refusal: "",
		deviceW: 0.0, deviceH: 0.0, drawnFrame: -1, stillFrames: PICTURE_SETTLED_FRAMES,
	};
	icons[icon as int32].held += 1;
	if ((freePlacements.length as int32) > 0) {
		const index: int32 = freePlacements.pop();
		placements[index] = row;
		return index;
	}
	placements.push(row);
	return (placements.length as int32) - 1;
}

export function iconOf(index: int32): IconId { return placements[index].icon; }

export function iconTile(index: int32): int32 { return placements[index].tile; }

function dropTile(this ref row: IconPlacement): void {
	if (row.tile >= 0) { glyphAtlas.release(row.tile); }
	row.tile = -1;
	row.maskWidth = 0;
	row.maskHeight = 0;
}

export function releaseIconTile(index: int32): void { placements[index].dropTile(); }

export function retargetIconPlacement(index: int32, icon: IconId): boolean {
	requireIcon(icon, "setIcon");
	const old: int32 = placements[index].icon as int32;
	if (old == (icon as int32)) { return false; }
	icons[icon as int32].held += 1;
	icons[old].held -= 1;
	placements[index].dropTile();
	placements[index].icon = icon;
	placements[index].refusal = "";
	return true;
}

export function releaseIconPlacement(index: int32): void {
	placements[index].dropTile();
	const icon: int32 = placements[index].icon as int32;
	icons[icon].held -= 1;
	freePlacements.push(index);
}

function pageSides(maskWidth: int32, maskHeight: int32): [int32, int32] {
	const room: int32 = glyphAtlas.pageSize - GLYPH_GUTTER;
	const longest: int32 = maskWidth > maskHeight ? maskWidth : maskHeight;
	if (longest <= room) { return [maskWidth, maskHeight]; }
	const fit: float64 = (room as float64) / (longest as float64);
	const width: int32 = Math.floor((maskWidth as float64) * fit + 0.5) as int32;
	const height: int32 = Math.floor((maskHeight as float64) * fit + 0.5) as int32;
	return [width < 1 ? 1 : width, height < 1 ? 1 : height];
}

function settled(this ref row: IconPlacement, deviceW: float32, deviceH: float32): boolean {
	if (Math.abs(deviceW - row.deviceW) > ICON_SIZE_NOISE ||
		Math.abs(deviceH - row.deviceH) > ICON_SIZE_NOISE) {
		if (row.tile >= 0) { row.stillFrames = 0; }
		row.deviceW = deviceW;
		row.deviceH = deviceH;
	}
	if (row.drawnFrame != glyphAtlas.frame) {
		row.drawnFrame = glyphAtlas.frame;
		row.stillFrames += 1;
	}
	return row.stillFrames > PICTURE_SETTLED_FRAMES;
}

function near(held: int32, wanted: int32): boolean {
	return wanted <= held * ICON_SUPERSAMPLE && held <= wanted * ICON_SUPERSAMPLE;
}

function shows(
	this row: IconPlacement, maskWidth: int32, maskHeight: int32, settling: boolean,
): boolean {
	if (row.tile < 0) { return false; }
	if (row.maskWidth == maskWidth && row.maskHeight == maskHeight) { return true; }
	return settling && near(row.maskWidth, maskWidth) && near(row.maskHeight, maskHeight);
}

function remask(index: int32, maskWidth: int32, maskHeight: int32): boolean {
	placements[index].dropTile();
	const acquired = acquireIconMask(glyphAtlas, placements[index].icon, maskWidth, maskHeight);
	if (!acquired.ok) {
		refusedIcons += 1;
		if (placements[index].refusal != acquired.error) {
			reportedIcons += 1;
			console.log(`void2d: an icon mask was refused (${acquired.error})`);
		}
		placements[index].refusal = acquired.error;
		return false;
	}
	placements[index].tile = acquired.value;
	placements[index].maskWidth = maskWidth;
	placements[index].maskHeight = maskHeight;
	placements[index].refusal = "";
	return true;
}

function undrawn(refused: boolean, exact: boolean): PlacedIcon {
	return { drawn: false, refused, settling: false, exact, glyph: hidden };
}

// Where a quad of `size` device pixels, centred on an icon of `deviceSize`, starts past the pixel
// the icon's origin is in; a settled icon starts on a whole pixel.
function pixelStart(
	origin: float32, scale: float32, deviceSize: float32, size: float32, settling: boolean,
): float32 {
	const centred: float32 = origin * scale + (deviceSize - size) * 0.5;
	const start: float32 = settling
		? centred
		: Math.floor((centred + 0.5) as float64) as float32;
	const pixel: float32 = Math.floor((origin * scale) as float64) as float32;
	return start - pixel;
}

export function placeIcon(
	index: int32,
	width: float32,
	height: float32,
	world: Transform2D,
	scale: float32,
	oneView: boolean = true,
): PlacedIcon {
	const exact: boolean = isPixelExact(world);
	const linear: float32 = exact
		? world.a
		: Math.sqrt(Math.abs(world.a * world.d - world.b * world.c)) as float32;
	const devicePerLocal: float32 = linear * scale;
	const deviceW: float32 = width * devicePerLocal;
	const deviceH: float32 = height * devicePerLocal;
	const maskWidth: int32 = maskSide(deviceW);
	const maskHeight: int32 = maskSide(deviceH);
	if (maskWidth == 0 || maskHeight == 0) {
		placements[index].dropTile();
		return undrawn(false, exact);
	}
	const settling: boolean = oneView && !placements[index].settled(deviceW, deviceH);
	const [tileWidth, tileHeight] = pageSides(maskWidth, maskHeight);
	if (!placements[index].shows(tileWidth, tileHeight, settling) &&
		!remask(index, tileWidth, tileHeight)) {
		return undrawn(true, exact);
	}
	const tile: GlyphTile = glyphAtlas.tile(placements[index].tile);
	const [u0, v0, u1, v1] = tile.uvRect();
	const supersample: float32 = ICON_SUPERSAMPLE as float32;
	const quadW: float32 = settling ? deviceW : (maskWidth as float32) / supersample;
	const quadH: float32 = settling ? deviceH : (maskHeight as float32) / supersample;
	const w: float32 = exact ? quadW : quadW / devicePerLocal;
	const h: float32 = exact ? quadH : quadH / devicePerLocal;
	const glyph: PlacedGlyph = {
		tile: placements[index].tile,
		page: tile.page,
		x: exact ? pixelStart(world.tx, scale, deviceW, w, settling) : (width - w) * 0.5,
		y: exact ? pixelStart(world.ty, scale, deviceH, h, settling) : (height - h) * 0.5,
		w,
		h,
		u0,
		v0,
		u1,
		v1,
		run: NO_RUN,
	};
	return { drawn: true, refused: false, settling, exact, glyph };
}
