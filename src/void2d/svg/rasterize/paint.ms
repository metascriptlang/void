import {
	PAINT_COLOR,
	PAINT_LINEAR_GRADIENT,
	PAINT_NONE,
	PAINT_RADIAL_GRADIENT,
	Paint,
} from "../image";
import { floatToInt } from "../text";
import { sqrtf } from "../xform";
import { Rasterizer } from "./state";
import { clampf } from "./float";

export class Cache {
	kind: int32 = PAINT_NONE;
	alpha: int32 = 0;
	xform: float32[] = [0, 0, 0, 0, 0, 0];
	colors: int32[] = [];
}

function div255(x: int32): int32 {
	return ((x + 1) * 257) >> 16;
}

function applyOpacity(alpha: int32, u: float32): int32 {
	const scaled: float32 = clampf(u, 0.0, 1.0) * 256.0;
	const iu = floatToInt(scaled);
	return ((alpha & 255) * iu) >> 8;
}

function lerpAlpha(a0: int32, a1: int32, u: float32): int32 {
	const scaled: float32 = clampf(u, 0.0, 1.0) * 256.0;
	const iu = floatToInt(scaled);
	return (a0 * (256 - iu) + a1 * iu) >> 8;
}

export function initPaint(cache: Cache, paint: Paint, opacity: float32): void {
	cache.kind = paint.kind;
	if (paint.kind == PAINT_COLOR) {
		cache.alpha = applyOpacity(paint.alpha, opacity);
		return;
	}
	const grad = paint.gradient;
	if (grad == null) {
		throw new Error("void2d svg: a gradient paint has no gradient");
	}
	for (let i: int32 = 0; i < 6; i++) {
		cache.xform[i] = grad.xform[i];
	}
	while ((cache.colors.length as int32) < 256) {
		cache.colors.push(0);
	}
	const nstops = grad.stops.length as int32;
	if (nstops == 0) {
		for (let i: int32 = 0; i < 256; i++) {
			cache.colors[i] = 0;
		}
	} else if (nstops == 1) {
		const alpha = applyOpacity(grad.stops[0].alpha, opacity);
		for (let i: int32 = 0; i < 256; i++) {
			cache.colors[i] = alpha;
		}
	} else {
		let ca = applyOpacity(grad.stops[0].alpha, opacity);
		let cb: int32 = 0;
		let ua = clampf(grad.stops[0].offset, 0.0, 1.0);
		let ub = clampf(grad.stops[nstops - 1].offset, ua, 1.0);
		let scaled: float32 = ua * 255.0;
		let ia = floatToInt(scaled);
		scaled = ub * 255.0;
		let ib = floatToInt(scaled);
		for (let i: int32 = 0; i < ia; i++) {
			cache.colors[i] = ca;
		}
		for (let i: int32 = 0; i < nstops - 1; i++) {
			ca = applyOpacity(grad.stops[i].alpha, opacity);
			cb = applyOpacity(grad.stops[i + 1].alpha, opacity);
			ua = clampf(grad.stops[i].offset, 0.0, 1.0);
			ub = clampf(grad.stops[i + 1].offset, 0.0, 1.0);
			scaled = ua * 255.0;
			ia = floatToInt(scaled);
			scaled = ub * 255.0;
			ib = floatToInt(scaled);
			const count = ib - ia;
			if (count <= 0) {
				continue;
			}
			let u: float32 = 0.0;
			const du: float32 = 1.0 / (count as float32);
			for (let j: int32 = 0; j < count; j++) {
				cache.colors[ia + j] = lerpAlpha(ca, cb, u);
				u = u + du;
			}
		}
		for (let i = ib; i < 256; i++) {
			cache.colors[i] = cb;
		}
	}
}

function blendAlpha(
	dst: Span<uint8>,
	at: int32,
	cover: int32,
	ca: int32,
): void {
	let a = div255(cover * ca);
	const ia = 255 - a;
	a += div255(ia * (dst[at] as int32));
	dst[at] = (a & 255) as uint8;
}

export function scanlineSolid(
	r: Rasterizer,
	dst: Span<uint8>,
	row: int32,
	count: int32,
	x: int32,
	y: int32,
	tx: float32,
	ty: float32,
	scale: float32,
	cache: Cache,
): void {
	match (cache.kind) {
		PAINT_COLOR => {
			for (let i: int32 = 0; i < count; i++) {
				blendAlpha(dst, row + x + i, r.scanline[x + i] as int32, cache.alpha);
			}
		},
		PAINT_LINEAR_GRADIENT => {
			const t = cache.xform;
			let fx: float32 = ((x as float32) - tx) / scale;
			const fy: float32 = ((y as float32) - ty) / scale;
			const dx: float32 = 1.0 / scale;
			for (let i: int32 = 0; i < count; i++) {
				const gy: float32 = fx * t[1] + fy * t[3] + t[5];
				const scaled: float32 = gy * 255.0;
				const ca = cache.colors[floatToInt(clampf(scaled, 0.0, 255.0))];
				blendAlpha(dst, row + x + i, r.scanline[x + i] as int32, ca);
				fx = fx + dx;
			}
		},
		PAINT_RADIAL_GRADIENT => {
			const t = cache.xform;
			let fx: float32 = ((x as float32) - tx) / scale;
			const fy: float32 = ((y as float32) - ty) / scale;
			const dx: float32 = 1.0 / scale;
			for (let i: int32 = 0; i < count; i++) {
				const gx: float32 = fx * t[0] + fy * t[2] + t[4];
				const gy: float32 = fx * t[1] + fy * t[3] + t[5];
				const gsq: float32 = gx * gx + gy * gy;
				const gd: float32 = sqrtf(gsq);
				const scaled: float32 = gd * 255.0;
				const ca = cache.colors[floatToInt(clampf(scaled, 0.0, 255.0))];
				blendAlpha(dst, row + x + i, r.scanline[x + i] as int32, ca);
				fx = fx + dx;
			}
		},
		_ => {
			throw new Error(
				`void2d svg: paint kind ${cache.kind} is not a colour or a gradient`,
			);
		},
	};
}
