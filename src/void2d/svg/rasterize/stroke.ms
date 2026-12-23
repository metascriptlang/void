import { LineCap, LineJoin, Shape } from "../image";
import { floatToInt } from "../text";
import { NSVG_PI, sqrtf } from "../xform";
import { CORNER, PointFlag, Rasterizer, SMOOTH } from "./state";
import { acosf, ceilf, fmodf } from "./float";
import {
	ptEquals,
	addPathPoint,
	appendPathPoint,
	duplicatePoints,
	addEdge,
	flattenPath,
} from "./flatten";
import { Corner, addCap } from "./strokeCap";
import {
	bevelJoin,
	miterJoin,
	roundJoin,
	straightJoin,
} from "./strokeJoin";

const NORMALIZE_EPSILON: float32 = 1e-6;
const MITER_EPSILON: float32 = 0.000001;
export const MITER_SCALE_LIMIT: float32 = 600.0;

// nsvg__normalize: the unit direction lands in r.ndx, r.ndy; the result is the length.
function normalize(r: Rasterizer, x: float32, y: float32): float32 {
	const sum: float32 = x * x + y * y;
	const d: float32 = sqrtf(sum);
	let nx: float32 = x;
	let ny: float32 = y;
	if (d > NORMALIZE_EPSILON) {
		const id: float32 = 1.0 / d;
		nx = x * id;
		ny = y * id;
	}
	r.ndx = nx;
	r.ndy = ny;
	return d;
}

function initClosed(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p0: int32,
	p1: int32,
	lineWidth: float32,
): void {
	const w: float32 = lineWidth * 0.5;
	const len = normalize(r, r.px[p1] - r.px[p0], r.py[p1] - r.py[p0]);
	const dx = r.ndx;
	const dy = r.ndy;
	const mx: float32 = dx * len * 0.5;
	const my: float32 = dy * len * 0.5;
	const px: float32 = r.px[p0] + mx;
	const py: float32 = r.py[p0] + my;
	const dlx: float32 = dy;
	const dly: float32 = -dx;
	left.x = px - dlx * w;
	left.y = py - dly * w;
	right.x = px + dlx * w;
	right.y = py + dly * w;
}

function curveDivs(radius: float32, arc: float32, tol: float32): int32 {
	const ratio: float32 = radius / (radius + tol);
	const da: float32 = acosf(ratio) * 2.0;
	const span: float32 = arc / da;
	let divs = floatToInt(ceilf(span));
	if (divs < 2) {
		divs = 2;
	}
	return divs;
}

function expandStroke(
	r: Rasterizer,
	npoints: int32,
	closed: boolean,
	lineJoin: LineJoin,
	lineCap: LineCap,
	lineWidth: float32,
): void {
	const half: float32 = lineWidth * 0.5;
	const ncap = curveDivs(half, NSVG_PI, r.tessTol);
	const left = new Corner();
	const right = new Corner();
	const firstLeft = new Corner();
	const firstRight = new Corner();
	let p0: int32 = 0;
	let p1: int32 = 0;
	let s: int32 = 0;
	let e: int32 = 0;
	if (closed) {
		p0 = npoints - 1;
		p1 = 0;
		s = 0;
		e = npoints;
	} else {
		p0 = 0;
		p1 = 1;
		s = 1;
		e = npoints - 1;
	}

	if (closed) {
		initClosed(r, left, right, p0, p1, lineWidth);
		firstLeft.x = left.x;
		firstLeft.y = left.y;
		firstRight.x = right.x;
		firstRight.y = right.y;
	} else {
		normalize(r, r.px[p1] - r.px[p0], r.py[p1] - r.py[p0]);
		addCap(r, left, right, p0, r.ndx, r.ndy, lineWidth, lineCap, ncap, false);
	}

	for (let j = s; j < e; j++) {
		if (r.pflags[p1].has(PointFlag.Corner)) {
			if (lineJoin == LineJoin.Round) {
				roundJoin(r, left, right, p0, p1, lineWidth, ncap);
			} else if (lineJoin == LineJoin.Bevel || r.pflags[p1].has(PointFlag.Bevel)) {
				bevelJoin(r, left, right, p0, p1, lineWidth);
			} else {
				miterJoin(r, left, right, p0, p1, lineWidth);
			}
		} else {
			straightJoin(r, left, right, p1, lineWidth);
		}
		p0 = p1;
		p1 += 1;
	}

	if (closed) {
		addEdge(r, firstLeft.x, firstLeft.y, left.x, left.y);
		addEdge(r, right.x, right.y, firstRight.x, firstRight.y);
	} else {
		normalize(r, r.px[p1] - r.px[p0], r.py[p1] - r.py[p0]);
		const dx: float32 = -r.ndx;
		const dy: float32 = -r.ndy;
		addCap(r, right, left, p1, dx, dy, lineWidth, lineCap, ncap, true);
	}
}

function prepareStroke(
	r: Rasterizer,
	miterLimit: float32,
	lineJoin: LineJoin,
): void {
	let p0 = r.npoints - 1;
	let p1: int32 = 0;
	for (let i: int32 = 0; i < r.npoints; i++) {
		const length = normalize(r, r.px[p1] - r.px[p0], r.py[p1] - r.py[p0]);
		r.pdx[p0] = r.ndx;
		r.pdy[p0] = r.ndy;
		r.plen[p0] = length;
		p0 = p1;
		p1 += 1;
	}

	p0 = r.npoints - 1;
	p1 = 0;
	for (let j: int32 = 0; j < r.npoints; j++) {
		const dlx0: float32 = r.pdy[p0];
		const dly0: float32 = -r.pdx[p0];
		const dlx1: float32 = r.pdy[p1];
		const dly1: float32 = -r.pdx[p1];
		let dmx: float32 = (dlx0 + dlx1) * 0.5;
		let dmy: float32 = (dly0 + dly1) * 0.5;
		const dmr2: float32 = dmx * dmx + dmy * dmy;
		if (dmr2 > MITER_EPSILON) {
			let s2: float32 = 1.0 / dmr2;
			if (s2 > MITER_SCALE_LIMIT) {
				s2 = MITER_SCALE_LIMIT;
			}
			dmx = dmx * s2;
			dmy = dmy * s2;
		}
		r.pdmx[p1] = dmx;
		r.pdmy[p1] = dmy;

		const corner = r.pflags[p1].has(PointFlag.Corner);
		let flags = corner ? CORNER : SMOOTH;
		const cross: float32 = r.pdx[p1] * r.pdy[p0] - r.pdx[p0] * r.pdy[p1];
		if (cross > 0.0) {
			flags = flags.incl(PointFlag.Left);
		}
		if (corner) {
			const limited: float32 = dmr2 * miterLimit * miterLimit;
			if (limited < 1.0 || lineJoin != LineJoin.Miter) {
				flags = flags.incl(PointFlag.Bevel);
			}
		}
		r.pflags[p1] = flags;
		p0 = p1;
		p1 += 1;
	}
}

function strokeSegment(
	r: Rasterizer,
	miterLimit: float32,
	lineJoin: LineJoin,
	lineCap: LineCap,
	lineWidth: float32,
): void {
	prepareStroke(r, miterLimit, lineJoin);
	expandStroke(r, r.npoints, false, lineJoin, lineCap, lineWidth);
}

// Strokes the flattened path a dash at a time, each as an open path.
function strokeDashes(
	r: Rasterizer,
	shape: Shape,
	scale: float32,
	closed: boolean,
	lineWidth: float32,
): void {
	const miterLimit = shape.miterLimit;
	const lineJoin = shape.strokeLineJoin;
	const lineCap = shape.strokeLineCap;
	const count = shape.strokeDashCount;
	let idash: int32 = 0;
	let dashState = true;
	let totalDist: float32 = 0.0;
	if (closed) {
		appendPathPoint(r, r.px[0], r.py[0], r.pflags[0]);
	}
	duplicatePoints(r);
	r.npoints = 0;
	let curX: float32 = r.qx[0];
	let curY: float32 = r.qy[0];
	appendPathPoint(r, curX, curY, r.qflags[0]);

	let allDashLen: float32 = 0.0;
	for (let j: int32 = 0; j < count; j++) {
		allDashLen = allDashLen + shape.strokeDashArray[j];
	}
	if ((count & 1) != 0) {
		allDashLen = allDashLen * 2.0;
	}
	let dashOffset: float32 = fmodf(shape.strokeDashOffset, allDashLen);
	if (dashOffset < 0.0) {
		dashOffset = dashOffset + allDashLen;
	}
	while (dashOffset > shape.strokeDashArray[idash]) {
		dashOffset = dashOffset - shape.strokeDashArray[idash];
		idash = (idash + 1) % count;
	}
	let dashLen: float32 = (shape.strokeDashArray[idash] - dashOffset) * scale;

	let j: int32 = 1;
	while (j < r.nq) {
		const dx: float32 = r.qx[j] - curX;
		const dy: float32 = r.qy[j] - curY;
		const dsq: float32 = dx * dx + dy * dy;
		const dist: float32 = sqrtf(dsq);
		const reach: float32 = totalDist + dist;
		if (reach > dashLen) {
			const d: float32 = (dashLen - totalDist) / dist;
			const x: float32 = curX + dx * d;
			const y: float32 = curY + dy * d;
			addPathPoint(r, x, y, CORNER);
			if (r.npoints > 1 && dashState) {
				strokeSegment(r, miterLimit, lineJoin, lineCap, lineWidth);
			}
			dashState = !dashState;
			idash = (idash + 1) % count;
			dashLen = shape.strokeDashArray[idash] * scale;
			curX = x;
			curY = y;
			totalDist = 0.0;
			r.npoints = 0;
			appendPathPoint(r, curX, curY, CORNER);
		} else {
			totalDist = totalDist + dist;
			curX = r.qx[j];
			curY = r.qy[j];
			appendPathPoint(r, curX, curY, r.qflags[j]);
			j += 1;
		}
	}
	if (r.npoints > 1 && dashState) {
		strokeSegment(r, miterLimit, lineJoin, lineCap, lineWidth);
	}
}

export function flattenShapeStroke(
	r: Rasterizer,
	shape: Shape,
	scale: float32,
): void {
	const lineJoin = shape.strokeLineJoin;
	const lineCap = shape.strokeLineCap;
	const lineWidth: float32 = shape.strokeWidth * scale;
	for (const path of shape.paths) {
		flattenPath(r, path.pts, path.npts, scale, CORNER);
		if (r.npoints < 2) {
			continue;
		}

		let closed = path.closed;
		const last = r.npoints - 1;
		if (ptEquals(r.px[last], r.py[last], r.px[0], r.py[0], r.distTol)) {
			r.npoints -= 1;
			closed = true;
		}

		if (shape.strokeDashCount > 0) {
			strokeDashes(r, shape, scale, closed, lineWidth);
		} else {
			prepareStroke(r, shape.miterLimit, lineJoin);
			expandStroke(r, r.npoints, closed, lineJoin, lineCap, lineWidth);
		}
	}
}
