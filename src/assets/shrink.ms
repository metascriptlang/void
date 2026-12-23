// Void Asset — a picture at a smaller size: each texel is the mean of the area it covers, weighted by
// alpha so a clear texel's hidden colour does not show.

import { floatOf, halfOf } from "./hdrHalf";

struct Reach {
	texel: int32;
	share: float64;
}

// The texels of a row of `from` under texel `at` of a row of `to`, and how much of each.
function reaches(at: int32, from: int32, to: int32): Reach[] {
	const step = (from as float64) / (to as float64);
	const start = (at as float64) * step;
	const end = start + step;
	const found: Reach[] = [];
	for (let texel = Math.floor(start) as int32; texel < from && (texel as float64) < end; texel++) {
		const share = Math.min(end, (texel as float64) + 1.0) - Math.max(start, texel as float64);
		if (share > 0.0) { found.push({ texel: texel, share: share }); }
	}
	return found;
}

function byteOf(value: float64): uint32 {
	return Math.min(255.0, Math.max(0.0, Math.floor(value + 0.5))) as uint32;
}

export struct PictureSize {
	width: int32;
	height: int32;
}

// `width` by `height` in the same shape and never larger: no longer than either limit, or, to `cover`
// them, no shorter than both. A limit of 0 is none. imageLoad.c is the same rule in the page.
export function within(
	width: int32, height: int32, maxWidth: int32, maxHeight: int32, cover: boolean,
): PictureSize {
	const wide = maxWidth > 0 ? Math.min(width, maxWidth) : width;
	const high = maxHeight > 0 ? Math.min(height, maxHeight) : height;
	if (wide == width && high == height) { return { width: width, height: height }; }
	const across = (width as int64) * (high as int64);
	const down = (height as int64) * (wide as int64);
	const covers = cover && maxWidth > 0 && maxHeight > 0;
	return (across >= down) != covers
		? { width: wide, height: Math.max(1, (down / (width as int64)) as int32) }
		: { width: Math.max(1, (across / (height as int64)) as int32), height: high };
}

export function shrunk(
	pixels: readonly uint32[], width: int32, height: int32, toWidth: int32, toHeight: int32,
): uint32[] {
	const columns: Reach[][] = [];
	for (let x: int32 = 0; x < toWidth; x++) { columns.push(reaches(x, width, toWidth)); }
	const out: uint32[] = new Array(toWidth * toHeight);
	for (let y: int32 = 0; y < toHeight; y++) {
		const rows = reaches(y, height, toHeight);
		for (let x: int32 = 0; x < toWidth; x++) {
			let red: float64 = 0.0;
			let green: float64 = 0.0;
			let blue: float64 = 0.0;
			let alpha: float64 = 0.0;
			let area: float64 = 0.0;
			for (const row of rows) {
				for (const column of columns[x]) {
					const texel = pixels[row.texel * width + column.texel];
					const share = row.share * column.share;
					const opacity = share * ((texel >> 24) as float64);
					red += opacity * ((texel & 255) as float64);
					green += opacity * (((texel >> 8) & 255) as float64);
					blue += opacity * (((texel >> 16) & 255) as float64);
					alpha += opacity;
					area += share;
				}
			}
			out[y * toWidth + x] = alpha <= 0.0 ? 0 : byteOf(red / alpha) | (byteOf(green / alpha) << 8) |
				(byteOf(blue / alpha) << 16) | (byteOf(alpha / area) << 24);
		}
	}
	return out;
}

// The same of a float image. Its mean is the plain one: an EXR's colour is multiplied by its alpha already.
export function shrunkHalves(
	halves: readonly uint16[], width: int32, height: int32, toWidth: int32, toHeight: int32,
): uint16[] {
	const columns: Reach[][] = [];
	for (let x: int32 = 0; x < toWidth; x++) { columns.push(reaches(x, width, toWidth)); }
	const out: uint16[] = new Array<uint16>(toWidth * toHeight * 4);
	let sums: Vec<float64> = new Array(4);
	for (let y: int32 = 0; y < toHeight; y++) {
		const rows = reaches(y, height, toHeight);
		for (let x: int32 = 0; x < toWidth; x++) {
			for (let k: int32 = 0; k < 4; k++) { sums[k] = 0.0; }
			let area: float64 = 0.0;
			for (const row of rows) {
				for (const column of columns[x]) {
					const at: int32 = (row.texel * width + column.texel) * 4;
					const share = row.share * column.share;
					for (let k: int32 = 0; k < 4; k++) { sums[k] += share * (floatOf(halves[at + k]) as float64); }
					area += share;
				}
			}
			for (let k: int32 = 0; k < 4; k++) { out[(y * toWidth + x) * 4 + k] = halfOf((sums[k] / area) as float32); }
		}
	}
	return out;
}
