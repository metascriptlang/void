import { makeGlyphBitmapSubpixel, rasterize } from "../../trueType/rasterize";
import {
	COVERAGE_RASTER_BAD_HANDLE,
	COVERAGE_RASTER_BOX_MISMATCH,
	COVERAGE_RASTER_OUTSIDE_PAGE,
	COVERAGE_RASTER_WRONG_PAGE_KIND,
	PAGE_COVERAGE,
	faceAt,
	state,
} from "../state";
import { glyphShape, isSynthetic, validFace, void2dGlyphScale } from "../faces/lookup";
import { shapeBox } from "../outline";
import { markDirtyBox, pageKindName, tileOutside, validPage } from "./table";

when (voidSprites) {
	import { spriteInk } from "../faces/sprites";
}

when (js || (c && (macos || ios || emcc))) {
	import { void2dGlyphTileBox } from "../faces/boxes";
	import { platformFill } from "../platform";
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
	if (p.kind != PAGE_COVERAGE) {
		console.error(
			`void2d: a coverage tile was aimed at a ${pageKindName(p.kind)} page`,
		);
		return COVERAGE_RASTER_WRONG_PAGE_KIND;
	}
	if (tileOutside(p, x, y, w, h)) {
		console.error(
			`void2d: glyph tile ${w}x${h} at (${x},${y}) falls outside its ${p.size} page`,
		);
		return COVERAGE_RASTER_OUTSIDE_PAGE;
	}
	const scale = void2dGlyphScale(face, sizePx);
	const f = faceAt(face);
	const at: int32 = y * p.size + x;
	let handled: boolean = false;
	when (voidSprites) {
		if (f.sprite) {
			handled = true;
			const ink = spriteInk(face, glyph, sizePx);
			if (
				ink == null ||
				ink.box.x1 - ink.box.x0 != w ||
				ink.box.y1 - ink.box.y0 != h
			) {
				console.error(
					`void2d: sprite tile ${w}x${h} does not match glyph ${glyph}'s ink box`,
				);
				return COVERAGE_RASTER_BOX_MISMATCH;
			}
			for (let row: int32 = 0; row < h; row++) {
				for (let col: int32 = 0; col < w; col++) {
					p.texels[at + row * p.size + col] =
						ink.pixels[ink.origin + row * ink.stride + col];
				}
			}
		}
	}
	when (js || (c && (macos || ios || emcc))) {
		const platform = f.platform;
		if (!handled && platform != null) {
			handled = true;
			let box: Vec<int32> = [0, 0, 0, 0];
			void2dGlyphTileBox(face, glyph, sizePx, shiftX, box);
			if (
				box[2] - box[0] != w ||
				box[3] - box[1] != h ||
				!platformFill(
					platform,
					glyph,
					sizePx,
					shiftX,
					f.skew,
					f.emboldenUnits * scale,
					box[0],
					box[1],
					p.texels[at .. p.texels.length],
					w,
					h,
					p.size,
				)
			) {
				console.error(
					`void2d: platform tile ${w}x${h} does not match glyph ${glyph}'s ink box`,
				);
				return COVERAGE_RASTER_BOX_MISMATCH;
			}
		}
	}
	if (!handled) {
		if (isSynthetic(f)) {
			const vertices = glyphShape(f, glyph);
			const box = shapeBox(vertices, scale, shiftX);
			if (vertices.length > 0) {
				rasterize(
					p.texels[at .. p.texels.length],
					w,
					h,
					p.size,
					0.35,
					vertices,
					scale,
					scale,
					shiftX,
					0.0,
					box.x0,
					box.y0,
					true,
				);
			}
		} else {
			makeGlyphBitmapSubpixel(
				f.info,
				p.texels[at .. p.texels.length],
				w,
				h,
				p.size,
				scale,
				scale,
				shiftX,
				0.0,
				glyph,
			);
		}
	}
	markDirtyBox(p, x, y, w, h);
	return 0;
}
