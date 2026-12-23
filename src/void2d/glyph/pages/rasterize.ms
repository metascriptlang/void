import { makeGlyphBitmapSubpixel, rasterize } from "../../trueType/rasterize";
import {
	COVERAGE_RASTER_BAD_HANDLE,
	COVERAGE_RASTER_BOX_MISMATCH,
	COVERAGE_RASTER_OUTSIDE_PAGE,
	COVERAGE_RASTER_WRONG_PAGE_KIND,
	GlyphPage,
	PAGE_COVERAGE,
	faceAt,
	state,
} from "../state";
import { glyphShape, isSynthetic, validFace, void2dGlyphScale } from "../faces/lookup";
import { shapeBox } from "../outline";
import { holdsBox, holdsKind, markDirtyBox, validPage } from "./table";

when (voidSprites) {
	import { spriteInk } from "../faces/sprites";
}

when (js || (c && (macos || ios || emcc))) {
	import { void2dGlyphTileBox } from "../faces/boxes";
	import { platformFill } from "../platform";
	import { PlatformHandle } from "../platformHandle";
}

struct Tile {
	face: int32;
	glyph: int32;
	sizePx: float32;
	shiftX: float32;
	page: GlyphPage;
	at: int32;
	w: int32;
	h: int32;
}

when (voidSprites) {
	function fillSprite(this tile: Tile): boolean {
		const w = tile.w;
		const h = tile.h;
		const page = tile.page;
		const ink = spriteInk(tile.face, tile.glyph, tile.sizePx);
		if (
			ink == null ||
			ink.box.x1 - ink.box.x0 != w ||
			ink.box.y1 - ink.box.y0 != h
		) {
			console.error(
				`void2d: sprite tile ${w}x${h} does not match glyph ${tile.glyph}'s ink box`,
			);
			return false;
		}
		for (let row: int32 = 0; row < h; row++) {
			for (let col: int32 = 0; col < w; col++) {
				page.texels[tile.at + row * page.size + col] =
					ink.pixels[ink.origin + row * ink.stride + col];
			}
		}
		return true;
	}
}

when (js || (c && (macos || ios || emcc))) {
	function fillPlatform(this tile: Tile, platform: PlatformHandle): boolean {
		const f = faceAt(tile.face);
		const texels = tile.page.texels;
		let box: Vec<int32> = [0, 0, 0, 0];
		void2dGlyphTileBox(tile.face, tile.glyph, tile.sizePx, tile.shiftX, box);
		const filled =
			box[2] - box[0] == tile.w &&
			box[3] - box[1] == tile.h &&
			platformFill(
				platform,
				tile.glyph,
				tile.sizePx,
				tile.shiftX,
				f.skew,
				f.emboldenUnits * void2dGlyphScale(tile.face, tile.sizePx),
				box[0],
				box[1],
				texels[tile.at .. texels.length],
				tile.w,
				tile.h,
				tile.page.size,
			);
		if (!filled) {
			console.error(
				`void2d: platform tile ${tile.w}x${tile.h} does not match ` +
					`glyph ${tile.glyph}'s ink box`,
			);
		}
		return filled;
	}
}

function fillSynthetic(this tile: Tile, scale: float32): void {
	const vertices = glyphShape(faceAt(tile.face), tile.glyph);
	if (vertices.length == 0) {
		return;
	}
	const box = shapeBox(vertices, scale, tile.shiftX);
	const texels = tile.page.texels;
	rasterize(
		texels[tile.at .. texels.length],
		tile.w,
		tile.h,
		tile.page.size,
		0.35,
		vertices,
		scale,
		scale,
		tile.shiftX,
		0.0,
		box.x0,
		box.y0,
		true,
	);
}

function draw(this tile: Tile): boolean {
	const f = faceAt(tile.face);
	when (voidSprites) {
		if (f.sprite) {
			return tile.fillSprite();
		}
	}
	when (js || (c && (macos || ios || emcc))) {
		const platform = f.platform;
		if (platform != null) {
			return tile.fillPlatform(platform);
		}
	}
	const scale = void2dGlyphScale(tile.face, tile.sizePx);
	if (isSynthetic(f)) {
		tile.fillSynthetic(scale);
		return true;
	}
	const texels = tile.page.texels;
	makeGlyphBitmapSubpixel(
		f.info,
		texels[tile.at .. texels.length],
		tile.w,
		tile.h,
		tile.page.size,
		scale,
		scale,
		tile.shiftX,
		0.0,
		tile.glyph,
	);
	return true;
}

export function void2dGlyphRasterize(
	face: int32,
	glyph: int32,
	sizePx: float32,
	shiftX: float32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	if (!validFace(face) || !validPage(page) || w <= 0 || h <= 0) {
		return COVERAGE_RASTER_BAD_HANDLE;
	}
	const p = state.pages[page];
	if (!p.holdsKind(PAGE_COVERAGE, "a", "coverage")) {
		return COVERAGE_RASTER_WRONG_PAGE_KIND;
	}
	if (!p.holdsBox("glyph", x, y, w, h)) {
		return COVERAGE_RASTER_OUTSIDE_PAGE;
	}
	const at: int32 = y * p.size + x;
	const tile: Tile = { face, glyph, sizePx, shiftX, page: p, at, w, h };
	if (!tile.draw()) {
		return COVERAGE_RASTER_BOX_MISMATCH;
	}
	markDirtyBox(p, x, y, w, h);
	return 0;
}
