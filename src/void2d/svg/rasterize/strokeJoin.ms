import { floatToInt } from "../text";
import { NSVG_PI, absf } from "../xform";
import { Rasterizer } from "./state";
import { cosf, sinf, atan2f, ceilf } from "./float";
import { addEdge } from "./flatten";
import { Corner } from "./strokeCap";

export const PT_CORNER: int32 = 1;
export const PT_BEVEL: int32 = 2;
export const PT_LEFT: int32 = 4;

export function bevelJoin(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p0: int32,
	p1: int32,
	lineWidth: float32,
): void {
	const w: float32 = lineWidth * 0.5;
	const dlx0: float32 = r.pdy[p0];
	const dly0: float32 = -r.pdx[p0];
	const dlx1: float32 = r.pdy[p1];
	const dly1: float32 = -r.pdx[p1];
	const x1 = r.px[p1];
	const y1 = r.py[p1];
	const lx0: float32 = x1 - dlx0 * w;
	const ly0: float32 = y1 - dly0 * w;
	const rx0: float32 = x1 + dlx0 * w;
	const ry0: float32 = y1 + dly0 * w;
	const lx1: float32 = x1 - dlx1 * w;
	const ly1: float32 = y1 - dly1 * w;
	const rx1: float32 = x1 + dlx1 * w;
	const ry1: float32 = y1 + dly1 * w;
	addEdge(r, lx0, ly0, left.x, left.y);
	addEdge(r, lx1, ly1, lx0, ly0);
	addEdge(r, right.x, right.y, rx0, ry0);
	addEdge(r, rx0, ry0, rx1, ry1);
	left.x = lx1;
	left.y = ly1;
	right.x = rx1;
	right.y = ry1;
}

export function miterJoin(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p0: int32,
	p1: int32,
	lineWidth: float32,
): void {
	const w: float32 = lineWidth * 0.5;
	const dlx0: float32 = r.pdy[p0];
	const dly0: float32 = -r.pdx[p0];
	const dlx1: float32 = r.pdy[p1];
	const dly1: float32 = -r.pdx[p1];
	const x1 = r.px[p1];
	const y1 = r.py[p1];
	let lx1: float32 = 0.0;
	let ly1: float32 = 0.0;
	let rx1: float32 = 0.0;
	let ry1: float32 = 0.0;
	if ((r.pflags[p1] & PT_LEFT) != 0) {
		const lx0: float32 = x1 - r.pdmx[p1] * w;
		const ly0: float32 = y1 - r.pdmy[p1] * w;
		lx1 = lx0;
		ly1 = ly0;
		addEdge(r, lx1, ly1, left.x, left.y);
		const rx0: float32 = x1 + dlx0 * w;
		const ry0: float32 = y1 + dly0 * w;
		rx1 = x1 + dlx1 * w;
		ry1 = y1 + dly1 * w;
		addEdge(r, right.x, right.y, rx0, ry0);
		addEdge(r, rx0, ry0, rx1, ry1);
	} else {
		const lx0: float32 = x1 - dlx0 * w;
		const ly0: float32 = y1 - dly0 * w;
		lx1 = x1 - dlx1 * w;
		ly1 = y1 - dly1 * w;
		addEdge(r, lx0, ly0, left.x, left.y);
		addEdge(r, lx1, ly1, lx0, ly0);
		const rx0: float32 = x1 + r.pdmx[p1] * w;
		const ry0: float32 = y1 + r.pdmy[p1] * w;
		rx1 = rx0;
		ry1 = ry0;
		addEdge(r, right.x, right.y, rx1, ry1);
	}
	left.x = lx1;
	left.y = ly1;
	right.x = rx1;
	right.y = ry1;
}

export function roundJoin(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p0: int32,
	p1: int32,
	lineWidth: float32,
	ncap: int32,
): void {
	const w: float32 = lineWidth * 0.5;
	const dlx0: float32 = r.pdy[p0];
	const dly0: float32 = -r.pdx[p0];
	const dlx1: float32 = r.pdy[p1];
	const dly1: float32 = -r.pdx[p1];
	const a0 = atan2f(dly0, dlx0);
	const a1 = atan2f(dly1, dlx1);
	let da: float32 = a1 - a0;
	if (da < NSVG_PI) {
		const turned: float32 = NSVG_PI * 2;
		da = da + turned;
	}
	if (da > NSVG_PI) {
		const turned: float32 = NSVG_PI * 2;
		da = da - turned;
	}
	const arcs: float32 = (absf(da) / NSVG_PI) * (ncap as float32);
	let n = floatToInt(ceilf(arcs));
	if (n < 2) {
		n = 2;
	}
	if (n > ncap) {
		n = ncap;
	}
	let lx = left.x;
	let ly = left.y;
	let rx = right.x;
	let ry = right.y;
	const x1 = r.px[p1];
	const y1 = r.py[p1];
	for (let i: int32 = 0; i < n; i++) {
		const u: float32 = (i as float32) / ((n - 1) as float32);
		const a: float32 = a0 + u * da;
		const ax: float32 = cosf(a) * w;
		const ay: float32 = sinf(a) * w;
		const lx1: float32 = x1 - ax;
		const ly1: float32 = y1 - ay;
		const rx1: float32 = x1 + ax;
		const ry1: float32 = y1 + ay;
		addEdge(r, lx1, ly1, lx, ly);
		addEdge(r, rx, ry, rx1, ry1);
		lx = lx1;
		ly = ly1;
		rx = rx1;
		ry = ry1;
	}
	left.x = lx;
	left.y = ly;
	right.x = rx;
	right.y = ry;
}

export function straightJoin(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p1: int32,
	lineWidth: float32,
): void {
	const w: float32 = lineWidth * 0.5;
	const lx: float32 = r.px[p1] - r.pdmx[p1] * w;
	const ly: float32 = r.py[p1] - r.pdmy[p1] * w;
	const rx: float32 = r.px[p1] + r.pdmx[p1] * w;
	const ry: float32 = r.py[p1] + r.pdmy[p1] * w;
	addEdge(r, lx, ly, left.x, left.y);
	addEdge(r, right.x, right.y, rx, ry);
	left.x = lx;
	left.y = ly;
	right.x = rx;
	right.y = ry;
}
