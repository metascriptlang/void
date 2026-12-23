import { getGlyphBitmapBoxSubpixel } from "../../trueType/rasterize";
import { faceAt } from "../state";
import { needSlots, putBox } from "../spans";
import { shapeBox } from "../outline";
import {
	glyphShape,
	isSynthetic,
	validFace,
	void2dGlyphFaceIsPlatform,
	void2dGlyphScale,
} from "./lookup";

when (voidSprites) {
	import { spriteInk } from "./sprites";
}

when (js || (c && (macos || ios || emcc))) {
	import { platformBox } from "../platform";
}

export function void2dGlyphBox(
	face: int32,
	glyph: int32,
	sizePx: float32,
	shiftX: float32,
	out: Span<int32>,
): void {
	needSlots("void2dGlyphBox", out.length as int64, 4);
	out[0] = 0;
	out[1] = 0;
	out[2] = 0;
	out[3] = 0;
	if (!validFace(face)) {
		return;
	}
	const scale = void2dGlyphScale(face, sizePx);
	const f = faceAt(face);
	when (voidSprites) {
		if (f.sprite) {
			const ink = spriteInk(face, glyph, sizePx);
			if (ink != null) {
				putBox(out, ink.box);
			}
			return;
		}
	}
	when (js || (c && (macos || ios || emcc))) {
		const platform = f.platform;
		if (platform != null) {
			putBox(
				out,
				platformBox(
					platform,
					glyph,
					sizePx,
					shiftX,
					f.skew,
					f.emboldenUnits * scale,
				),
			);
			return;
		}
	}
	if (isSynthetic(f)) {
		const vertices = glyphShape(f, glyph);
		putBox(out, shapeBox(vertices, scale, shiftX));
		return;
	}
	putBox(
		out,
		getGlyphBitmapBoxSubpixel(f.info, glyph, scale, scale, shiftX, 0.0),
	);
}

// CoreText and the browser antialias up to a pixel past the ink box they report (GPUI's raster_bounds,
// gpui_platform_apple/src/text_system.rs:649).
const PLATFORM_TILE_MARGIN: int32 = 1;

export function void2dGlyphTileBox(
	face: int32,
	glyph: int32,
	sizePx: float32,
	shiftX: float32,
	out: Span<int32>,
): void {
	void2dGlyphBox(face, glyph, sizePx, shiftX, out);
	if (void2dGlyphFaceIsPlatform(face) == 0 || out[2] <= out[0] || out[3] <= out[1]) {
		return;
	}
	out[0] -= PLATFORM_TILE_MARGIN;
	out[1] -= PLATFORM_TILE_MARGIN;
	out[2] += PLATFORM_TILE_MARGIN;
	out[3] += PLATFORM_TILE_MARGIN;
}
