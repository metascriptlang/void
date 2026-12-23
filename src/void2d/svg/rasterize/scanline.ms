import { FillRule } from "../image";
import { floatToInt } from "../text";
import { Rasterizer } from "./state";
import { roundf } from "./float";
import { Cache, scanlineSolid } from "./paint";

export const SUBSAMPLES: int32 = 5;
const FIXSHIFT: int32 = 10;
export const FIX: int32 = 1024;
const FIXMASK: int32 = 1023;
const MAX_WEIGHT: int32 = 51;
export const INT32_LIMIT: float32 = 2147483648.0;

function rowStepToInt(value: float32): int32 {
	if (value >= INT32_LIMIT) {
		return 2147483647;
	}
	if (value <= -INT32_LIMIT) {
		return -2147483647 - 1;
	}
	return floatToInt(value);
}

function addActive(r: Rasterizer, e: int32, startPoint: float32): int32 {
	let z: int32 = 0;
	if (r.freelist >= 0) {
		z = r.freelist;
		r.freelist = r.anext[z];
	} else {
		z = r.na;
		r.na += 1;
		if (z >= (r.ax.length as int32)) {
			r.ax.push(0);
			r.adx.push(0);
			r.aey.push(0.0);
			r.adir.push(0);
			r.anext.push(-1);
		}
	}
	const dxdy: float32 = (r.ex1[e] - r.ex0[e]) / (r.ey1[e] - r.ey0[e]);
	if (dxdy < 0) {
		const scaled: float32 = (FIX as float32) * -dxdy;
		r.adx[z] = rowStepToInt(-roundf(scaled));
	} else {
		const scaled: float32 = (FIX as float32) * dxdy;
		r.adx[z] = rowStepToInt(roundf(scaled));
	}
	const run: float32 = dxdy * (startPoint - r.ey0[e]);
	const at: float32 = r.ex0[e] + run;
	const fixed: float32 = (FIX as float32) * at;
	r.ax[z] = floatToInt(roundf(fixed));
	r.aey[z] = r.ey1[e];
	r.anext[z] = -1;
	r.adir[z] = r.edir[e];
	return z;
}

function fillScanline(r: Rasterizer, x0: int32, x1: int32): void {
	const len = r.width;
	let i = x0 >> FIXSHIFT;
	let j = x1 >> FIXSHIFT;
	if (i < r.xmin) {
		r.xmin = i;
	}
	if (j > r.xmax) {
		r.xmax = j;
	}
	if (i < len && j >= 0) {
		if (i == j) {
			r.scanline[i] = ((r.scanline[i] +
				(((x1 - x0) * MAX_WEIGHT) >> FIXSHIFT)) &
				255) as uint8;
		} else {
			if (i >= 0) {
				r.scanline[i] = ((r.scanline[i] +
					(((FIX - (x0 & FIXMASK)) * MAX_WEIGHT) >> FIXSHIFT)) &
					255) as uint8;
			} else {
				i = -1;
			}
			if (j < len) {
				r.scanline[j] = ((r.scanline[j] +
					(((x1 & FIXMASK) * MAX_WEIGHT) >> FIXSHIFT)) &
					255) as uint8;
			} else {
				j = len;
			}
			i += 1;
			while (i < j) {
				r.scanline[i] = ((r.scanline[i] + MAX_WEIGHT) & 255) as uint8;
				i += 1;
			}
		}
	}
}

function fillActiveEdges(r: Rasterizer, head: int32, fillRule: FillRule): void {
	let x0: int32 = 0;
	let w: int32 = 0;
	let e = head;
	match (fillRule) {
		FillRule.NonZero => {
			while (e >= 0) {
				if (w == 0) {
					x0 = r.ax[e];
					w += r.adir[e];
				} else {
					const x1 = r.ax[e];
					w += r.adir[e];
					if (w == 0) {
						fillScanline(r, x0, x1);
					}
				}
				e = r.anext[e];
			}
		},
		FillRule.EvenOdd => {
			while (e >= 0) {
				if (w == 0) {
					x0 = r.ax[e];
					w = 1;
				} else {
					const x1 = r.ax[e];
					w = 0;
					fillScanline(r, x0, x1);
				}
				e = r.anext[e];
			}
		},
	};
}

// Steps every active edge to the next sample row and frees those that end above it.
function stepActive(r: Rasterizer, head: int32, scany: float32): int32 {
	let active = head;
	let prev: int32 = -1;
	let z = active;
	while (z >= 0) {
		const next = r.anext[z];
		if (r.aey[z] <= scany) {
			if (prev < 0) {
				active = next;
			} else {
				r.anext[prev] = next;
			}
			r.anext[z] = r.freelist;
			r.freelist = z;
		} else {
			r.ax[z] = r.ax[z] + r.adx[z];
			prev = z;
		}
		z = next;
	}
	return active;
}

function resortActive(r: Rasterizer, head: int32): int32 {
	let active = head;
	let changed = true;
	while (changed) {
		changed = false;
		let before: int32 = -1;
		let t = active;
		while (t >= 0 && r.anext[t] >= 0) {
			const q = r.anext[t];
			if (r.ax[t] > r.ax[q]) {
				r.anext[t] = r.anext[q];
				r.anext[q] = t;
				if (before < 0) {
					active = q;
				} else {
					r.anext[before] = q;
				}
				before = q;
				changed = true;
			} else {
				before = t;
				t = r.anext[t];
			}
		}
	}
	return active;
}

function insertActive(r: Rasterizer, active: int32, n: int32): int32 {
	if (active < 0) {
		return n;
	}
	if (r.ax[n] < r.ax[active]) {
		r.anext[n] = active;
		return n;
	}
	let p = active;
	while (r.anext[p] >= 0 && r.ax[r.anext[p]] < r.ax[n]) {
		p = r.anext[p];
	}
	r.anext[n] = r.anext[p];
	r.anext[p] = n;
	return active;
}

export function rasterizeSortedEdges(
	r: Rasterizer,
	dst: Span<uint8>,
	tx: float32,
	ty: float32,
	scale: float32,
	cache: Cache,
	fillRule: FillRule,
): void {
	let active: int32 = -1;
	let e: int32 = 0;
	for (let y: int32 = 0; y < r.height; y++) {
		for (let i: int32 = 0; i < r.width; i++) {
			r.scanline[i] = 0;
		}
		r.xmin = r.width;
		r.xmax = 0;
		for (let s: int32 = 0; s < SUBSAMPLES; s++) {
			const scany: float32 = ((y * SUBSAMPLES + s) as float32) + 0.5;
			active = stepActive(r, active, scany);
			active = resortActive(r, active);
			while (e < r.nedges && r.ey0[e] <= scany) {
				if (r.ey1[e] > scany) {
					active = insertActive(r, active, addActive(r, e, scany));
				}
				e += 1;
			}
			if (active >= 0) {
				fillActiveEdges(r, active, fillRule);
			}
		}

		r.xmin = Math.max(r.xmin, 0);
		r.xmax = Math.min(r.xmax, r.width - 1);
		if (r.xmin <= r.xmax) {
			scanlineSolid(
				r,
				dst,
				y * r.width,
				r.xmax - r.xmin + 1,
				r.xmin,
				y,
				tx,
				ty,
				scale,
				cache,
			);
		}
	}
}
