import { CAP_BUTT, CAP_ROUND, CAP_SQUARE } from "../image";
import { NSVG_PI } from "../xform";
import { Rasterizer } from "./state";
import { cosf, sinf } from "./float";
import { addEdge } from "./flatten";

export class Corner {
	x: float32 = 0.0;
	y: float32 = 0.0;
}

function closeCap(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	lx: float32,
	ly: float32,
	rx: float32,
	ry: float32,
	connect: boolean,
): void {
	if (connect) {
		addEdge(r, left.x, left.y, lx, ly);
		addEdge(r, rx, ry, right.x, right.y);
	}
	left.x = lx;
	left.y = ly;
	right.x = rx;
	right.y = ry;
}

function straightCap(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	px: float32,
	py: float32,
	dx: float32,
	dy: float32,
	w: float32,
	connect: boolean,
): void {
	const dlx: float32 = dy;
	const dly: float32 = -dx;
	const lx: float32 = px - dlx * w;
	const ly: float32 = py - dly * w;
	const rx: float32 = px + dlx * w;
	const ry: float32 = py + dly * w;
	addEdge(r, lx, ly, rx, ry);
	closeCap(r, left, right, lx, ly, rx, ry, connect);
}

function roundCap(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p: int32,
	dx: float32,
	dy: float32,
	lineWidth: float32,
	ncap: int32,
	connect: boolean,
): void {
	const w: float32 = lineWidth * 0.5;
	const px = r.px[p];
	const py = r.py[p];
	const dlx: float32 = dy;
	const dly: float32 = -dx;
	let lx: float32 = 0.0;
	let ly: float32 = 0.0;
	let rx: float32 = 0.0;
	let ry: float32 = 0.0;
	let prevx: float32 = 0.0;
	let prevy: float32 = 0.0;
	for (let i: int32 = 0; i < ncap; i++) {
		const fraction: float32 = (i as float32) / ((ncap - 1) as float32);
		const a: float32 = fraction * NSVG_PI;
		const ax: float32 = cosf(a) * w;
		const ay: float32 = sinf(a) * w;
		const x: float32 = px - dlx * ax - dx * ay;
		const y: float32 = py - dly * ax - dy * ay;
		if (i > 0) {
			addEdge(r, prevx, prevy, x, y);
		}
		prevx = x;
		prevy = y;
		if (i == 0) {
			lx = x;
			ly = y;
		} else if (i == ncap - 1) {
			rx = x;
			ry = y;
		}
	}
	closeCap(r, left, right, lx, ly, rx, ry, connect);
}

export function addCap(
	r: Rasterizer,
	left: Corner,
	right: Corner,
	p: int32,
	dx: float32,
	dy: float32,
	lineWidth: float32,
	lineCap: int32,
	ncap: int32,
	connect: boolean,
): void {
	const w: float32 = lineWidth * 0.5;
	match (lineCap) {
		CAP_BUTT => {
			straightCap(r, left, right, r.px[p], r.py[p], dx, dy, w, connect);
		},
		CAP_SQUARE => {
			const px: float32 = r.px[p] - dx * w;
			const py: float32 = r.py[p] - dy * w;
			straightCap(r, left, right, px, py, dx, dy, w, connect);
		},
		CAP_ROUND => {
			roundCap(r, left, right, p, dx, dy, lineWidth, ncap, connect);
		},
		_ => {
			throw new Error(
				`void2d svg: line cap ${lineCap} is not butt, round or square`,
			);
		},
	};
}
