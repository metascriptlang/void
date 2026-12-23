import { Rasterizer } from "./state";

function cmpEdge(r: Rasterizer, order: int32[], a: int32, b: int32): int32 {
	const ya = r.ey0[order[a]];
	const yb = r.ey0[order[b]];
	if (ya < yb) {
		return -1;
	}
	if (ya > yb) {
		return 1;
	}
	return 0;
}

function swapAt(order: int32[], a: int32, b: int32): void {
	const t = order[a];
	order[a] = order[b];
	order[b] = t;
}

// The qsort of the Windows C runtime that svgMask.c links, step by step: ties among edges that
// start on one y0 keep the order this quicksort leaves them in, and a stable sort would not.
function qsortEdges(r: Rasterizer, order: int32[], n: int32): void {
	if (n < 2) {
		return;
	}
	const lostk: int32[] = [];
	const histk: int32[] = [];
	let lo: int32 = 0;
	let hi: int32 = n - 1;
	while (true) {
		const size = hi - lo + 1;
		let descend = false;
		if (size <= 8) {
			let top = hi;
			while (top > lo) {
				let max = lo;
				for (let p = lo + 1; p <= top; p++) {
					if (cmpEdge(r, order, p, max) > 0) {
						max = p;
					}
				}
				swapAt(order, max, top);
				top -= 1;
			}
		} else {
			let mid = lo + (size >> 1);
			if (cmpEdge(r, order, lo, mid) > 0) {
				swapAt(order, lo, mid);
			}
			if (cmpEdge(r, order, lo, hi) > 0) {
				swapAt(order, lo, hi);
			}
			if (cmpEdge(r, order, mid, hi) > 0) {
				swapAt(order, mid, hi);
			}
			let loguy = lo;
			let higuy = hi;
			while (true) {
				if (mid > loguy) {
					loguy += 1;
					while (loguy < mid && cmpEdge(r, order, loguy, mid) <= 0) {
						loguy += 1;
					}
				}
				if (mid <= loguy) {
					loguy += 1;
					while (loguy <= hi && cmpEdge(r, order, loguy, mid) <= 0) {
						loguy += 1;
					}
				}
				higuy -= 1;
				while (higuy > mid && cmpEdge(r, order, higuy, mid) > 0) {
					higuy -= 1;
				}
				if (higuy < loguy) {
					break;
				}
				swapAt(order, loguy, higuy);
				if (mid == higuy) {
					mid = loguy;
				}
			}
			higuy += 1;
			if (mid < higuy) {
				higuy -= 1;
				while (higuy > mid && cmpEdge(r, order, higuy, mid) == 0) {
					higuy -= 1;
				}
			}
			if (mid >= higuy) {
				higuy -= 1;
				while (higuy > lo && cmpEdge(r, order, higuy, mid) == 0) {
					higuy -= 1;
				}
			}
			if (higuy - lo >= hi - loguy) {
				if (lo < higuy) {
					lostk.push(lo);
					histk.push(higuy);
				}
				if (loguy < hi) {
					lo = loguy;
					descend = true;
				}
			} else {
				if (loguy < hi) {
					lostk.push(loguy);
					histk.push(hi);
				}
				if (lo < higuy) {
					hi = higuy;
					descend = true;
				}
			}
		}
		if (descend) {
			continue;
		}
		if (lostk.length == 0) {
			return;
		}
		lo = lostk.pop();
		hi = histk.pop();
	}
}

export function sortEdges(r: Rasterizer): void {
	const n = r.nedges;
	const order: int32[] = [];
	for (let i: int32 = 0; i < n; i++) {
		order.push(i);
	}
	qsortEdges(r, order, n);
	const x0: float32[] = [];
	const y0: float32[] = [];
	const x1: float32[] = [];
	const y1: float32[] = [];
	const dir: int32[] = [];
	for (let i: int32 = 0; i < n; i++) {
		const e = order[i];
		x0.push(r.ex0[e]);
		y0.push(r.ey0[e]);
		x1.push(r.ex1[e]);
		y1.push(r.ey1[e]);
		dir.push(r.edir[e]);
	}
	r.ex0 = x0;
	r.ey0 = y0;
	r.ex1 = x1;
	r.ey1 = y1;
	r.edir = dir;
}
