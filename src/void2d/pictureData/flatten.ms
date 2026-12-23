import { Vec2, Color, Transform2D, vec2, inverse2d } from "../types";
import { GRADIENT_MAX_STOPS, GRADIENT_RAMP_FLOATS } from "../displayList";
import { FillRule } from "../fillTessellator";
import {
	PathVerb, StrokeStyle, Path, Loops, strokePath, dashPath, quadSegments, cubicSegments,
} from "../stroke";
import { PaintKind, GradientStop, Paint, unitFocal } from "./paint";
import { PictureDraw, Picture } from "./recorder";

export interface FlatGradient {
	kind: PaintKind;
	map: Transform2D;
	focal: Vec2;
	count: int32;
	ramp: float32[];
}

export interface FlatDraw {
	points: Vec2[];
	loopEnds: int32[];
	color: Color;
	rule: FillRule;
	gradient: FlatGradient | null;
}

function rampOf(stops: GradientStop[]): float32[] {
	const ramp: float32[] = [];
	for (let i: int32 = 0; i < GRADIENT_RAMP_FLOATS; i++) { ramp.push(0.0); }
	for (let i: int32 = 0; i < (stops.length as int32); i++) {
		const c: Color = stops[i].color;
		ramp[i] = stops[i].offset;
		ramp[GRADIENT_MAX_STOPS + i * 4] = c.r;
		ramp[GRADIENT_MAX_STOPS + i * 4 + 1] = c.g;
		ramp[GRADIENT_MAX_STOPS + i * 4 + 2] = c.b;
		ramp[GRADIENT_MAX_STOPS + i * 4 + 3] = c.a;
	}
	return ramp;
}

const NO_MAP: Transform2D = { a: 0.0, b: 0.0, c: 0.0, d: 0.0, tx: 0.0, ty: 0.0 };

// Points the gradient cannot place, a zero-length linear or a zero radius, take the last stop's
// colour, as SVG 1.1 §13.2.2 and §13.2.3 paint them; one stop paints its colour (§13.2.4).
function paintFlat(flat: FlatDraw, paint: Paint, drawMatrix: Transform2D): boolean {
	if (paint.kind == PaintKind.Solid) { return true; }
	const n: int32 = paint.stops.length as int32;
	const g: float32[] = paint.geometry;
	const toUser: Transform2D = drawMatrix * paint.matrix;
	if (toUser.a * toUser.d - toUser.b * toUser.c == 0.0) { return false; }
	const toGradient: Transform2D = inverse2d(toUser);
	let unit: Transform2D = NO_MAP;
	let focal: Vec2 = vec2(0.0, 0.0);
	if (paint.kind == PaintKind.Linear) {
		const dx: float32 = g[2] - g[0];
		const dy: float32 = g[3] - g[1];
		const len2: float32 = dx * dx + dy * dy;
		if (len2 > 0.0) {
			unit = { a: dx / len2, b: 0.0, c: dy / len2, d: 0.0, tx: -(g[0] * dx + g[1] * dy) / len2, ty: 0.0 };
		}
	} else if (g[2] > 0.0) {
		const r: float32 = g[2];
		unit = { a: 1.0 / r, b: 0.0, c: 0.0, d: 1.0 / r, tx: -g[0] / r, ty: -g[1] / r };
		focal = unitFocal(g);
	}
	if (n == 1 || (unit.a == 0.0 && unit.c == 0.0)) {
		flat.color = paint.stops[n - 1].color;
		return true;
	}
	flat.gradient = { kind: paint.kind, map: unit * toGradient, focal: focal, count: n, ramp: rampOf(paint.stops) };
	return true;
}

function closeLoop(out: FlatDraw, loopStart: int32): void {
	const n: int32 = (out.points.length as int32) - loopStart;
	if (n >= 3) {
		out.loopEnds.push(out.points.length as int32);
	} else {
		while ((out.points.length as int32) > loopStart) { out.points.pop(); }
	}
}

function maxStretch(m: Transform2D): float32 {
	const t: float32 = m.a * m.a + m.b * m.b + m.c * m.c + m.d * m.d;
	const det: float32 = m.a * m.d - m.b * m.c;
	const disc: float32 = Math.sqrt(Math.max(0.0, t * t - 4.0 * det * det)) as float32;
	return Math.sqrt((t + disc) / 2.0) as float32;
}

// The draw's path mapped back through its matrix, with SkPath::Iter's closing line before a close
// that does not end where the contour started, and its moveTo to the contour's start when a
// segment follows a close.
function userPath(p: Picture, d: PictureDraw, inv: Transform2D): Path {
	const path: Path = { verbs: [], pts: [] };
	let at: int32 = d.pointStart;
	let start: Vec2 = vec2(0.0, 0.0);
	let last: Vec2 = start;
	let closed: boolean = false;
	for (let vi: int32 = d.verbStart; vi < d.verbEnd; vi++) {
		const verb: int32 = p.verbs[vi];
		if (closed && verb != PathVerb.Move as int32 && verb != PathVerb.Close as int32) {
			path.verbs.push(PathVerb.Move as int32);
			path.pts.push(start);
			last = start;
		}
		closed = false;
		if (verb == PathVerb.Close as int32) {
			if (last.x != start.x || last.y != start.y) {
				path.verbs.push(PathVerb.Line as int32);
				path.pts.push(start);
				last = start;
			}
			path.verbs.push(verb);
			closed = true;
			continue;
		}
		const n: int32 = verb == PathVerb.Quad as int32 ? 2 : (verb == PathVerb.Cubic as int32 ? 3 : 1);
		path.verbs.push(verb);
		for (let k: int32 = 0; k < n; k++) {
			last = vec2(p.points[at], p.points[at + 1]) * inv;
			path.pts.push(last);
			at += 2;
		}
		if (verb == PathVerb.Move as int32) { start = last; }
	}
	return path;
}

function strokeDraw(p: Picture, d: PictureDraw, style: StrokeStyle, tolerance: float32): FlatDraw {
	const m: Transform2D = d.matrix;
	const flat: FlatDraw = { points: [], loopEnds: [], color: d.paint.color, rule: FillRule.NonZero, gradient: null };
	if (m.a * m.d - m.b * m.c == 0.0 || !paintFlat(flat, d.paint, m)) { return flat; }
	const userTolerance: float32 = tolerance / maxStretch(m);
	let path: Path = userPath(p, d, inverse2d(m));
	if ((style.dashes.length as int32) > 0) {
		path = dashPath(path, style.dashes, style.dashOffset, userTolerance);
	}
	const loops: Loops = strokePath(path, style, userTolerance);
	for (const q of loops.points) { flat.points.push(q * m); }
	flat.loopEnds = loops.loopEnds;
	return flat;
}

// Each draw's contours as point loops within `tolerance` local pixels of the curves; a stroke
// draw gives the outline its nonzero fill covers.
export function flatten(this p: Picture, tolerance: float32): FlatDraw[] {
	const out: FlatDraw[] = [];
	for (const d of p.draws) {
		const style: StrokeStyle | null = d.stroke;
		if (style != null) {
			const stroked: FlatDraw = strokeDraw(p, d, style, tolerance);
			if ((stroked.loopEnds.length as int32) > 0) { out.push(stroked); }
			continue;
		}
		const flat: FlatDraw = { points: [], loopEnds: [], color: d.paint.color, rule: d.rule, gradient: null };
		if (!paintFlat(flat, d.paint, d.matrix)) { continue; }
		let at: int32 = d.pointStart;
		let loopStart: int32 = 0;
		let x: float32 = 0.0;
		let y: float32 = 0.0;
		let startX: float32 = 0.0;
		let startY: float32 = 0.0;
		let reopen: boolean = false;
		for (let vi: int32 = d.verbStart; vi < d.verbEnd; vi++) {
			const verb: int32 = p.verbs[vi];
			if (reopen && verb != PathVerb.Move as int32 && verb != PathVerb.Close as int32) {
				flat.points.push(vec2(startX, startY));
				reopen = false;
			}
			if (verb == PathVerb.Move as int32) {
				reopen = false;
				closeLoop(flat, loopStart);
				loopStart = flat.points.length as int32;
				x = p.points[at];
				y = p.points[at + 1];
				startX = x;
				startY = y;
				at += 2;
				flat.points.push(vec2(x, y));
			} else if (verb == PathVerb.Line as int32) {
				x = p.points[at];
				y = p.points[at + 1];
				at += 2;
				flat.points.push(vec2(x, y));
			} else if (verb == PathVerb.Quad as int32) {
				const cx: float32 = p.points[at];
				const cy: float32 = p.points[at + 1];
				const ex: float32 = p.points[at + 2];
				const ey: float32 = p.points[at + 3];
				at += 4;
				const n: int32 = quadSegments(vec2(x, y), vec2(cx, cy), vec2(ex, ey), tolerance);
				for (let i: int32 = 1; i <= n; i++) {
					const t: float32 = (i as float32) / (n as float32);
					const u: float32 = 1.0 - t;
					flat.points.push(vec2(u * u * x + 2.0 * u * t * cx + t * t * ex, u * u * y + 2.0 * u * t * cy + t * t * ey));
				}
				x = ex;
				y = ey;
			} else if (verb == PathVerb.Cubic as int32) {
				const c1x: float32 = p.points[at];
				const c1y: float32 = p.points[at + 1];
				const c2x: float32 = p.points[at + 2];
				const c2y: float32 = p.points[at + 3];
				const ex: float32 = p.points[at + 4];
				const ey: float32 = p.points[at + 5];
				at += 6;
				const n: int32 = cubicSegments(vec2(x, y), vec2(c1x, c1y), vec2(c2x, c2y), vec2(ex, ey), tolerance);
				for (let i: int32 = 1; i <= n; i++) {
					const t: float32 = (i as float32) / (n as float32);
					const u: float32 = 1.0 - t;
					flat.points.push(vec2(
						u * u * u * x + 3.0 * u * u * t * c1x + 3.0 * u * t * t * c2x + t * t * t * ex,
						u * u * u * y + 3.0 * u * u * t * c1y + 3.0 * u * t * t * c2y + t * t * t * ey,
					));
				}
				x = ex;
				y = ey;
			} else {
				closeLoop(flat, loopStart);
				loopStart = flat.points.length as int32;
				x = startX;
				y = startY;
				reopen = true;
			}
		}
		closeLoop(flat, loopStart);
		if ((flat.loopEnds.length as int32) > 0) { out.push(flat); }
	}
	return out;
}
