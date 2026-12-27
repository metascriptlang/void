// The coverage mask of a one-colour picture, rasterized at its device size into the glyph atlas so
// a small still picture draws as one tinted quad in its labels' run. Skia Graphite sends its small
// paths the same way (graphite/Device.cpp chooseRenderer, RasterPathAtlas.cpp); the tile is keyed by
// content and scale with the position left out, as HWUI and Flutter's raster cache key theirs.

import { GlyphAtlas, retainKey, reserveKey, fillMask, release } from "./glyphAtlas";
import { glyphAtlas } from "./labelText";
import { Picture, FlatDraw, flatten } from "./pictureData";
import { FillTessellation, tessellateFill } from "./fillTessellator";
import { rasterizeTriangles } from "./trueType/rasterize";
import { floatBits } from "./floatBits";
import { Bounds2D } from "./types";
import { stop } from "./stop";

export const PICTURE_TOLERANCE_DEVICE_PX: float32 = 0.1;
// Flutter's RasterCache access_threshold: a changed picture is drawn in this many frames first.
export const PICTURE_SETTLED_FRAMES: int32 = 3;
// Skia's AtlasPathRenderer takes a path into its atlas up to 256 device pixels a side.
export const PICTURE_MASK_MAX_SIDE: int32 = 256;

export struct MaskBox {
	x: int32;
	y: int32;
	w: int32;
	h: int32;
}

export function maskBox(bounds: Bounds2D, scale: float32): MaskBox {
	const x: int32 = Math.floor(bounds.xMin * scale) as int32;
	const y: int32 = Math.floor(bounds.yMin * scale) as int32;
	return {
		x: x, y: y, w: (Math.ceil(bounds.xMax * scale) as int32) - x,
		h: (Math.ceil(bounds.yMax * scale) as int32) - y,
	};
}

const LANE_BITS: uint64 = 0xF;
const PICTURE_LANE: uint64 = 0xF;

// The low four bits are a packed glyph key's kind and variant lanes; no mask key has a variant, so
// a picture's key is never a glyph's or an icon's.
export function pictureMaskKey(hash: uint64, scale: float32): uint64 {
	let h: uint64 = hash ^ ((floatBits(scale) as uint64) << 16);
	h = (h ^ (h >> 33)) * 0xFF51AFD7ED558CCD;
	h = h ^ (h >> 33);
	return (h & ~LANE_BITS) | PICTURE_LANE;
}

// Each draw's exact area coverage, composited over the ones before it as their meshes would be.
export function rasterizePicture(p: Picture, scale: float32, box: MaskBox): Vec<uint8> {
	const size: int32 = box.w * box.h;
	const flats: FlatDraw[] = p.flatten(PICTURE_TOLERANCE_DEVICE_PX / scale);
	let out: Vec<uint8> = new Array<uint8>(size);
	const alone: boolean = p.draws.length == 1;
	for (const f of flats) {
		const fill: FillTessellation = tessellateFill(f.points, f.loopEnds, f.rule);
		let layer: Vec<uint8> = new Array<uint8>(size);
		rasterizeTriangles(layer, box.w, box.h, fill.positions, fill.triangles, scale, -box.x as float32, -box.y as float32);
		const alpha: float32 = alone ? 1.0 : f.color.a;
		for (let i: int32 = 0; i < size; i++) {
			if (layer[i] == 0) { continue; }
			const a: float32 = alpha * (layer[i] as float32);
			out[i] = (a + (out[i] as float32) * (1.0 - a / 255.0) + 0.5) as int32 as uint8;
		}
	}
	return out;
}

// The picture's tile, retained; -1 when it is too large or the atlas has no room now.
export function acquirePictureMask(atlas: GlyphAtlas, p: Picture, scale: float32, box: MaskBox): int32 {
	if (box.w < 1 || box.h < 1 || box.w > PICTURE_MASK_MAX_SIDE || box.h > PICTURE_MASK_MAX_SIDE) { return -1; }
	const key: uint64 = pictureMaskKey(p.hash, scale);
	const held: int32 = atlas.retainKey(key);
	if (held >= 0) { return held; }
	const tile = atlas.reserveKey(key, box.w, box.h);
	if (!tile.ok) { return -1; }
	const filled = atlas.fillMask(tile.value, rasterizePicture(p, scale, box));
	if (!filled.ok) { stop(`a picture mask tile refused its texels: ${filled.error.toString()}`); }
	return tile.value;
}

export function releasePictureMask(index: int32): void { glyphAtlas.release(index); }
