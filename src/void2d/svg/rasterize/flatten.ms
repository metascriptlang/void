import { Shape } from "../image";
import { absf } from "../xform";
import { PointFlag, Rasterizer, SMOOTH } from "./state";

export function ptEquals(
	x1: float32,
	y1: float32,
	x2: float32,
	y2: float32,
	tol: float32,
): boolean {
	const dx: float32 = x2 - x1;
	const dy: float32 = y2 - y1;
	const lhs: float32 = dx * dx + dy * dy;
	const rhs: float32 = tol * tol;
	return lhs < rhs;
}

function setPoint(
	r: Rasterizer,
	k: int32,
	x: float32,
	y: float32,
	flags: BitSet<PointFlag>,
): void {
	if (k >= (r.px.length as int32)) {
		r.px.push(0.0);
		r.py.push(0.0);
		r.pdx.push(0.0);
		r.pdy.push(0.0);
		r.plen.push(0.0);
		r.pdmx.push(0.0);
		r.pdmy.push(0.0);
		r.pflags.push(SMOOTH);
	}
	r.px[k] = x;
	r.py[k] = y;
	r.pflags[k] = flags;
}

export function addPathPoint(
	r: Rasterizer,
	x: float32,
	y: float32,
	flags: BitSet<PointFlag>,
): void {
	if (r.npoints > 0) {
		const last = r.npoints - 1;
		if (ptEquals(r.px[last], r.py[last], x, y, r.distTol)) {
			r.pflags[last] = r.pflags[last].union(flags);
			return;
		}
	}
	setPoint(r, r.npoints, x, y, flags);
	r.npoints += 1;
}

export function appendPathPoint(
	r: Rasterizer,
	x: float32,
	y: float32,
	flags: BitSet<PointFlag>,
): void {
	setPoint(r, r.npoints, x, y, flags);
	r.npoints += 1;
}

export function duplicatePoints(r: Rasterizer): void {
	while ((r.qx.length as int32) < r.npoints) {
		r.qx.push(0.0);
		r.qy.push(0.0);
		r.qflags.push(SMOOTH);
	}
	for (let i: int32 = 0; i < r.npoints; i++) {
		r.qx[i] = r.px[i];
		r.qy[i] = r.py[i];
		r.qflags[i] = r.pflags[i];
	}
	r.nq = r.npoints;
}

export function addEdge(
	r: Rasterizer,
	x0: float32,
	y0: float32,
	x1: float32,
	y1: float32,
): void {
	if (y0 == y1) {
		return;
	}
	const k = r.nedges;
	if (k >= (r.ex0.length as int32)) {
		r.ex0.push(0.0);
		r.ey0.push(0.0);
		r.ex1.push(0.0);
		r.ey1.push(0.0);
		r.edir.push(0);
	}
	r.nedges += 1;
	if (y0 < y1) {
		r.ex0[k] = x0;
		r.ey0[k] = y0;
		r.ex1[k] = x1;
		r.ey1[k] = y1;
		r.edir[k] = 1;
	} else {
		r.ex0[k] = x1;
		r.ey0[k] = y1;
		r.ex1[k] = x0;
		r.ey1[k] = y0;
		r.edir[k] = -1;
	}
}

function flattenCubicBez(
	r: Rasterizer,
	x1: float32,
	y1: float32,
	x2: float32,
	y2: float32,
	x3: float32,
	y3: float32,
	x4: float32,
	y4: float32,
	level: int32,
	kind: BitSet<PointFlag>,
): void {
	if (level > 10) {
		return;
	}
	const x12: float32 = (x1 + x2) * 0.5;
	const y12: float32 = (y1 + y2) * 0.5;
	const x23: float32 = (x2 + x3) * 0.5;
	const y23: float32 = (y2 + y3) * 0.5;
	const x34: float32 = (x3 + x4) * 0.5;
	const y34: float32 = (y3 + y4) * 0.5;
	const x123: float32 = (x12 + x23) * 0.5;
	const y123: float32 = (y12 + y23) * 0.5;
	const dx: float32 = x4 - x1;
	const dy: float32 = y4 - y1;
	const d2: float32 = absf((x2 - x4) * dy - (y2 - y4) * dx);
	const d3: float32 = absf((x3 - x4) * dy - (y3 - y4) * dx);
	const flat: float32 = (d2 + d3) * (d2 + d3);
	const limit: float32 = r.tessTol * (dx * dx + dy * dy);
	if (flat < limit) {
		addPathPoint(r, x4, y4, kind);
		return;
	}
	const x234: float32 = (x23 + x34) * 0.5;
	const y234: float32 = (y23 + y34) * 0.5;
	const x1234: float32 = (x123 + x234) * 0.5;
	const y1234: float32 = (y123 + y234) * 0.5;
	flattenCubicBez(
		r,
		x1,
		y1,
		x12,
		y12,
		x123,
		y123,
		x1234,
		y1234,
		level + 1,
		SMOOTH,
	);
	flattenCubicBez(
		r,
		x1234,
		y1234,
		x234,
		y234,
		x34,
		y34,
		x4,
		y4,
		level + 1,
		kind,
	);
}

export function flattenPath(
	r: Rasterizer,
	pts: float32[],
	npts: int32,
	scale: float32,
	kind: BitSet<PointFlag>,
): void {
	r.npoints = 0;
	const x0: float32 = pts[0] * scale;
	const y0: float32 = pts[1] * scale;
	addPathPoint(r, x0, y0, kind);
	for (let i: int32 = 0; i < npts - 1; i += 3) {
		const b = i * 2;
		const a0: float32 = pts[b] * scale;
		const a1: float32 = pts[b + 1] * scale;
		const a2: float32 = pts[b + 2] * scale;
		const a3: float32 = pts[b + 3] * scale;
		const a4: float32 = pts[b + 4] * scale;
		const a5: float32 = pts[b + 5] * scale;
		const a6: float32 = pts[b + 6] * scale;
		const a7: float32 = pts[b + 7] * scale;
		flattenCubicBez(r, a0, a1, a2, a3, a4, a5, a6, a7, 0, kind);
	}
}

export function flattenShape(r: Rasterizer, shape: Shape, scale: float32): void {
	for (const path of shape.paths) {
		flattenPath(r, path.pts, path.npts, scale, SMOOTH);
		const x0: float32 = path.pts[0] * scale;
		const y0: float32 = path.pts[1] * scale;
		addPathPoint(r, x0, y0, SMOOTH);
		let j = r.npoints - 1;
		for (let i: int32 = 0; i < r.npoints; i++) {
			addEdge(r, r.px[j], r.py[j], r.px[i], r.py[i]);
			j = i;
		}
	}
}
