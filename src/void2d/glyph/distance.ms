import {
	GlyphBox,
	Vertex,
	VERTEX_CUBIC,
	VERTEX_CURVE,
	VERTEX_LINE,
	truncInt,
} from "../trueType/fontInfo";
import { Point, tesselateCubic } from "../trueType/rasterize";
import {
	Crossing,
	crossingsOfRow,
	solveCubic,
	squaredDistance,
	windingAt,
} from "../trueType/sdf";
import { shortOf } from "./outline";

export const SDF_EM: float32 = 32.0;
export const SDF_PAD: int32 = 4;
export const SDF_EDGE: int32 = 191;
export const SDF_DIST_SCALE: float32 = 255.0 / 8.0;

const FLATTEN_REACH: float32 = 32000.0;
const FLATTEN_GRID_LIMIT: int32 = 16;

function minF(a: float32, b: float32): float32 {
	return a < b ? a : b;
}

function maxF(a: float32, b: float32): float32 {
	return a > b ? a : b;
}

function absF(value: float32): float32 {
	return Math.abs(value as float64) as float32;
}

function sqrtF(value: float32): float32 {
	return Math.sqrt(value as float64) as float32;
}

const EPS: float32 = 1.0 / 1024;
const EPS2: float32 = EPS * EPS;
const FAR: float32 = 999999.0;
const BOUND_SLACK: float32 = 1.0 / 64;

// A segment at the tile's scale, points named as stb_truetype's GetGlyphSDF names them: 0 its end, then a
// line's start, or a curve's control point and start. The box holds the points.
struct Edge {
	curve: boolean;
	x0: float32;
	y0: float32;
	x1: float32;
	y1: float32;
	x2: float32;
	y2: float32;
	inverse: float32;
	left: float32;
	top: float32;
	right: float32;
	bottom: float32;
}

function lineEdge(x0: float32, y0: float32, x1: float32, y1: float32, inverse: float32): Edge {
	return {
		curve: false, x0, y0, x1, y1, x2: x1, y2: y1, inverse,
		left: minF(x0, x1), top: minF(y0, y1), right: maxF(x0, x1), bottom: maxF(y0, y1),
	};
}

function curveEdge(
	x0: float32, y0: float32, x1: float32, y1: float32, x2: float32, y2: float32,
): Edge {
	const bx: float32 = x0 - 2 * x1 + x2;
	const by: float32 = y0 - 2 * y1 + y2;
	const len2: float32 = bx * bx + by * by;
	return {
		curve: true, x0, y0, x1, y1, x2, y2, inverse: len2 >= EPS2 ? 1.0 / len2 : 0.0,
		left: minF(minF(x0, x1), x2), top: minF(minF(y0, y1), y2),
		right: maxF(maxF(x0, x1), x2), bottom: maxF(maxF(y0, y1), y2),
	};
}

function edgesOf(verts: Vec<Vertex>, scaleX: float32, scaleY: float32): Vec<Edge> {
	let edges: Vec<Edge> = [];
	for (let i: int32 = 1; i < (verts.length as int32); i++) {
		const v = verts[i];
		const x0: float32 = (v.x as float32) * scaleX;
		const y0: float32 = (v.y as float32) * scaleY;
		const startX: float32 = (verts[i - 1].x as float32) * scaleX;
		const startY: float32 = (verts[i - 1].y as float32) * scaleY;
		if (v.kind == VERTEX_LINE) {
			const length: float32 = sqrtF(squaredDistance(startX, startY, x0, y0));
			if (length >= EPS) { edges.push(lineEdge(x0, y0, startX, startY, 1.0 / length)); }
		} else if (v.kind == VERTEX_CURVE) {
			edges.push(curveEdge(x0, y0, (v.cx as float32) * scaleX, (v.cy as float32) * scaleY,
				startX, startY));
		}
	}
	return edges;
}

function nearerOnLine(e: Edge, sx: float32, sy: float32, bound: float32): float32 {
	let minDist: float32 = bound;
	const dist2 = squaredDistance(e.x0, e.y0, sx, sy);
	if (dist2 < minDist * minDist) { minDist = sqrtF(dist2); }
	const dx: float32 = e.x1 - e.x0;
	const dy: float32 = e.y1 - e.y0;
	const px: float32 = e.x0 - sx;
	const py: float32 = e.y0 - sy;
	const dist: float32 = absF(dx * py - dy * px) * e.inverse;
	if (dist < minDist) {
		const t: float32 = -(px * dx + py * dy) / (dx * dx + dy * dy);
		if (t >= 0.0 && t <= 1.0) { minDist = dist; }
	}
	return minDist;
}

// The roots of the distance's derivative along the curve, into res; how many.
function nearestOnCurve(e: Edge, sx: float32, sy: float32, res: float32[]): int32 {
	const ax: float32 = e.x1 - e.x0;
	const ay: float32 = e.y1 - e.y0;
	const bx: float32 = e.x0 - 2 * e.x1 + e.x2;
	const by: float32 = e.y0 - 2 * e.y1 + e.y2;
	const mx: float32 = e.x0 - sx;
	const my: float32 = e.y0 - sy;
	if (e.inverse != 0.0) {
		const b: float32 = 3 * (ax * bx + ay * by) * e.inverse;
		const c: float32 = (2 * (ax * ax + ay * ay) + (mx * bx + my * by)) * e.inverse;
		const d: float32 = (mx * ax + my * ay) * e.inverse;
		return solveCubic(b, c, d, res);
	}
	const a: float32 = 3 * (ax * bx + ay * by);
	const b: float32 = 2 * (ax * ax + ay * ay) + (mx * bx + my * by);
	const c: float32 = mx * ax + my * ay;
	if (absF(a) < EPS2) {
		if (absF(b) < EPS2) { return 0; }
		res[0] = -c / b;
		return 1;
	}
	const discriminant: float32 = b * b - 4 * a * c;
	if (discriminant < 0) { return 0; }
	const root: float32 = sqrtF(discriminant);
	res[0] = (-b - root) / (2 * a);
	res[1] = (-b + root) / (2 * a);
	return 2;
}

function nearerOnCurve(
	e: Edge, sx: float32, sy: float32, bound: float32, res: float32[],
): float32 {
	let minDist: float32 = bound;
	const roots: int32 = nearestOnCurve(e, sx, sy, res);
	const end2 = squaredDistance(e.x0, e.y0, sx, sy);
	if (end2 < minDist * minDist) { minDist = sqrtF(end2); }
	for (let r: int32 = 0; r < roots; r++) {
		const t: float32 = res[r];
		if (t < 0.0 || t > 1.0) { continue; }
		const it: float32 = 1.0 - t;
		const px: float32 = it * it * e.x0 + 2 * t * it * e.x1 + t * t * e.x2;
		const py: float32 = it * it * e.y0 + 2 * t * it * e.y1 + t * t * e.y2;
		const dist2 = squaredDistance(px, py, sx, sy);
		if (dist2 < minDist * minDist) { minDist = sqrtF(dist2); }
	}
	return minDist;
}

export function distanceFill(
	verts: Vec<Vertex>,
	scale: float32,
	shiftX: float32,
	box: GlyphBox,
	outline: boolean,
	bias: float32,
	out: Span<uint8>,
	stride: int32,
): void {
	const edges: Vec<Edge> = edgesOf(verts, scale, -scale);
	let crossings: Vec<Crossing> = [];
	const hits: float32[] = new Array<float32>(4);
	const res: float32[] = new Array<float32>(3);
	// Past these distances the texel is 0 outside and 255 inside, whatever the distance is.
	const reachOutside: float32 = (outline ? 0.5 : (SDF_EDGE as float32) / SDF_DIST_SCALE) + bias;
	const reachInside: float32 = (outline ? 0.5 : ((255 - SDF_EDGE) as float32) / SDF_DIST_SCALE) - bias;
	for (let y: int32 = box.y0; y < box.y1; y++) {
		const sy: float32 = (y as float32) + 0.5;
		crossingsOfRow(sy / -scale, verts, hits, crossings);
		let before: float32 = FAR;
		for (let x: int32 = box.x0; x < box.x1; x++) {
			const sx: float32 = (x as float32) + 0.5 - shiftX;
			const inside: boolean = windingAt(sx / scale, crossings) != 0;
			// No edge is farther than one pixel past the left neighbour's nearest one, so the search
			// starts there and most curves never have their cubic solved.
			const bound: float32 = minF(before + 1.0, inside ? reachInside : reachOutside) + BOUND_SLACK;
			let minDist: float32 = bound;
			if (bound > 0.0) {
				for (const e of edges) {
					if (sx <= e.left - minDist || sx >= e.right + minDist ||
						sy <= e.top - minDist || sy >= e.bottom + minDist) { continue; }
					minDist = e.curve
						? nearerOnCurve(e, sx, sy, minDist, res) : nearerOnLine(e, sx, sy, minDist);
				}
			}
			before = minDist < bound ? minDist : FAR;
			const signed: float32 = inside ? minDist : -minDist;
			let val: float32 = 0.0;
			if (outline) {
				const covered: float32 = 0.5 + signed + bias;
				val = covered <= 0.0 ? 0.0 : covered >= 1.0 ? 255.0 : covered * 255.0 + 0.5;
			} else {
				val = (SDF_EDGE as float32) + SDF_DIST_SCALE * (signed + bias);
			}
			if (val < 0) { val = 0; } else if (val > 255) { val = 255; }
			out[(y - box.y0) * stride + (x - box.x0)] = (truncInt(val as float64) & 0xFF) as uint8;
		}
	}
}

function outlineQuantise(value: float32, grid: int32): int16 {
	return shortOf(
		Math.floor((value * (grid as float32) + 0.5) as float64) as float32,
	);
}

export struct Flattened {
	vertices: Vec<Vertex>;
	grid: int32;
}

export function flattenCubics(
	input: Vec<Vertex>,
	flatness: float32,
): Flattened {
	let reach: float32 = 1.0;
	const count = input.length as int32;
	for (let i: int32 = 0; i < count; i++) {
		const v = input[i];
		const used: int32 = match (v.kind) {
			VERTEX_CUBIC => 6,VERTEX_CURVE => 4,_ => 2,
		};
		for (let k: int32 = 0; k < used; k++) {
			const coordinate: int16 = match (k) {
				0 => v.x,1 => v.y,2 => v.cx,3 => v.cy,4 => v.cx1,_ => v.cy1,
			};
			const value = coordinate as float32;
			if (absF(value) > reach) {
				reach = absF(value);
			}
		}
	}
	let grid: int32 = 1;
	while (
		grid < FLATTEN_GRID_LIMIT &&
		reach * ((grid * 2) as float32) <= FLATTEN_REACH
	) {
		grid *= 2;
	}
	const flatnessSquared: float32 = flatness * flatness;
	let out: Vec<Vertex> = [];
	let px: float32 = 0.0;
	let py: float32 = 0.0;
	for (let i: int32 = 0; i < count; i++) {
		const v = input[i];
		if (v.kind == VERTEX_CUBIC) {
			let points: Vec<Point> = [];
			tesselateCubic(
				points,
				px,
				py,
				v.cx as float32,
				v.cy as float32,
				v.cx1 as float32,
				v.cy1 as float32,
				v.x as float32,
				v.y as float32,
				flatnessSquared,
				0,
			);
			for (let k: int32 = 0; k < (points.length as int32); k++) {
				out.push({
					x: outlineQuantise(points[k].x, grid),
					y: outlineQuantise(points[k].y, grid),
					cx: 0,
					cy: 0,
					cx1: 0,
					cy1: 0,
					kind: VERTEX_LINE,
				});
			}
		} else {
			out.push({
				x: outlineQuantise(v.x as float32, grid),
				y: outlineQuantise(v.y as float32, grid),
				cx: outlineQuantise(v.cx as float32, grid),
				cy: outlineQuantise(v.cy as float32, grid),
				cx1: v.cx1,
				cy1: v.cy1,
				kind: v.kind,
			});
		}
		px = v.x as float32;
		py = v.y as float32;
	}
	return { vertices: out, grid: grid };
}
