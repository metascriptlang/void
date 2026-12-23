export function areaAverage(
	src: uint32[],
	sw: int32,
	sh: int32,
	dst: uint32[],
	stride: int32,
	dw: int32,
	dh: int32,
): void {
	const total: int64 = (sw as int64) * (sh as int64);
	for (let oy: int32 = 0; oy < dh; oy++) {
		const y0: int64 = (oy as int64) * sh;
		const y1: int64 = y0 + sh;
		const iy0 = (y0 / dh) as int32;
		const iy1 = ((y1 - 1) / dh) as int32;
		for (let ox: int32 = 0; ox < dw; ox++) {
			const x0: int64 = (ox as int64) * sw;
			const x1: int64 = x0 + sw;
			const ix0 = (x0 / dw) as int32;
			const ix1 = ((x1 - 1) / dw) as int32;
			let s0: int64 = 0;
			let s1: int64 = 0;
			let s2: int64 = 0;
			let s3: int64 = 0;
			for (let iy: int32 = iy0; iy <= iy1; iy++) {
				const lowY: int64 = (iy as int64) * dh;
				const highY: int64 = ((iy as int64) + 1) * dh;
				const ya = lowY > y0 ? lowY : y0;
				const yb = highY < y1 ? highY : y1;
				for (let ix: int32 = ix0; ix <= ix1; ix++) {
					const lowX: int64 = (ix as int64) * dw;
					const highX: int64 = ((ix as int64) + 1) * dw;
					const xa = lowX > x0 ? lowX : x0;
					const xb = highX < x1 ? highX : x1;
					const weight = (xb - xa) * (yb - ya);
					const texel: uint32 = src[iy * sw + ix];
					s0 += weight * ((texel & 255) as int64);
					s1 += weight * (((texel >> 8) & 255) as int64);
					s2 += weight * (((texel >> 16) & 255) as int64);
					s3 += weight * (((texel >> 24) & 255) as int64);
				}
			}
			const half = total / 2;
			const r = ((s0 + half) / total) as uint32;
			const g = ((s1 + half) / total) as uint32;
			const b = ((s2 + half) / total) as uint32;
			const a = ((s3 + half) / total) as uint32;
			dst[oy * stride + ox] = r | (g << 8) | (b << 16) | (a << 24);
		}
	}
}

const ENLARGE_TAPS: int32 = 4;
const ENLARGE_UNIT: float64 = 4096.0;

struct EnlargeTaps {
	first: int32[];
	weight: int32[];
	total: int32[];
}

// swash's Mitchell filter (0.2.10 scale/bitmap/mod.rs:394), whose negative lobes are folded up: a premultiplied
// colour never passes its alpha and an edge never rings.
function mitchell(distance: float64): float64 {
	const x = Math.abs(distance);
	const weight = x < 1.0
		? (16.0 + x * x * (21.0 * x - 36.0)) / 18.0
		: x < 2.0 ? (32.0 + x * (-60.0 + x * (36.0 - 7.0 * x))) / 18.0 : 0.0;
	return Math.abs(weight);
}

function enlargeTaps(from: int32, to: int32): EnlargeTaps {
	const taps: EnlargeTaps = {
		first: new Array<int32>(to), weight: new Array<int32>(to * ENLARGE_TAPS), total: new Array<int32>(to),
	};
	for (let o: int32 = 0; o < to; o++) {
		const centre = (((2 * o + 1) as float64) * (from as float64)) / ((2 * to) as float64) - 0.5;
		taps.first[o] = (Math.floor(centre) as int32) - 1;
		for (let t: int32 = 0; t < ENLARGE_TAPS; t++) {
			const at: int32 = taps.first[o] + t;
			if (at < 0 || at >= from) { continue; }
			const weight = Math.floor(mitchell((at as float64) - centre) * ENLARGE_UNIT + 0.5) as int32;
			taps.weight[o * ENLARGE_TAPS + t] = weight;
			taps.total[o] += weight;
		}
	}
	return taps;
}

export function enlarge(
	src: uint32[],
	sw: int32,
	sh: int32,
	dst: uint32[],
	stride: int32,
	dw: int32,
	dh: int32,
): void {
	const across = enlargeTaps(sw, dw);
	const down = enlargeTaps(sh, dh);
	const rows: int32[] = new Array<int32>(4 * dw * sh);
	for (let y: int32 = 0; y < sh; y++) {
		for (let ox: int32 = 0; ox < dw; ox++) {
			const to: int32 = 4 * (y * dw + ox);
			for (let t: int32 = 0; t < ENLARGE_TAPS; t++) {
				const weight: int32 = across.weight[ox * ENLARGE_TAPS + t];
				if (weight == 0) { continue; }
				const texel: uint32 = src[y * sw + across.first[ox] + t];
				rows[to] += weight * ((texel & 255) as int32);
				rows[to + 1] += weight * (((texel >> 8) & 255) as int32);
				rows[to + 2] += weight * (((texel >> 16) & 255) as int32);
				rows[to + 3] += weight * (((texel >> 24) & 255) as int32);
			}
		}
	}
	for (let oy: int32 = 0; oy < dh; oy++) {
		for (let ox: int32 = 0; ox < dw; ox++) {
			let s0: int64 = 0;
			let s1: int64 = 0;
			let s2: int64 = 0;
			let s3: int64 = 0;
			for (let t: int32 = 0; t < ENLARGE_TAPS; t++) {
				const weight: int64 = down.weight[oy * ENLARGE_TAPS + t] as int64;
				if (weight == 0) { continue; }
				const from: int32 = 4 * ((down.first[oy] + t) * dw + ox);
				s0 += weight * (rows[from] as int64);
				s1 += weight * (rows[from + 1] as int64);
				s2 += weight * (rows[from + 2] as int64);
				s3 += weight * (rows[from + 3] as int64);
			}
			const total: int64 = (down.total[oy] as int64) * (across.total[ox] as int64);
			const half = total / 2;
			const r = ((s0 + half) / total) as uint32;
			const g = ((s1 + half) / total) as uint32;
			const b = ((s2 + half) / total) as uint32;
			const a = ((s3 + half) / total) as uint32;
			dst[oy * stride + ox] = r | (g << 8) | (b << 16) | (a << 24);
		}
	}
}
