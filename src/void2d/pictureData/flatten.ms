import { Vec2, Color, Transform2D, vec2, inverse2d } from "../types";
import { GRADIENT_MAX_STOPS, GRADIENT_RAMP_FLOATS } from "../displayList";
import { FillRule } from "../fillTessellator";
import {
	PathVerb, StrokeStyle, Path, Loops, strokePath, dashPath, quadSegments, cubicSegments,
} from "../stroke";
import { cubicAt, quadAt } from "../stroke/curve";
import { drawsSegment, pointCount } from "../stroke/path";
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
			unit = {
				a: dx / len2, b: 0.0, c: dy / len2, d: 0.0,
				tx: -(g[0] * dx + g[1] * dy) / len2, ty: 0.0,
			};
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
	flat.gradient = {
		kind: paint.kind, map: unit * toGradient, focal: focal, count: n, ramp: rampOf(paint.stops),
	};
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

function pointAt(p: Picture, at: int32): Vec2 { return vec2(p.points[at], p.points[at + 1]); }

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
		const verb: PathVerb = p.verbs[vi] as PathVerb;
		if (closed && drawsSegment(verb)) {
			path.verbs.push(PathVerb.Move as int32);
			path.pts.push(start);
			last = start;
		}
		closed = false;
		if (verb == PathVerb.Close) {
			if (last.x != start.x || last.y != start.y) {
				path.verbs.push(PathVerb.Line as int32);
				path.pts.push(start);
				last = start;
			}
			path.verbs.push(verb as int32);
			closed = true;
			continue;
		}
		path.verbs.push(verb as int32);
		for (let k: int32 = 0; k < pointCount(verb); k++) {
			last = pointAt(p, at) * inv;
			path.pts.push(last);
			at += 2;
		}
		if (verb == PathVerb.Move) { start = last; }
	}
	return path;
}

function strokeDraw(p: Picture, d: PictureDraw, style: StrokeStyle, tolerance: float32): FlatDraw {
	const m: Transform2D = d.matrix;
	const flat: FlatDraw = {
		points: [], loopEnds: [], color: d.paint.color, rule: FillRule.NonZero, gradient: null,
	};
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

function fillDraw(p: Picture, d: PictureDraw, tolerance: float32): FlatDraw {
	const flat: FlatDraw = {
		points: [], loopEnds: [], color: d.paint.color, rule: d.rule, gradient: null,
	};
	if (!paintFlat(flat, d.paint, d.matrix)) { return flat; }
	let at: int32 = d.pointStart;
	let loopStart: int32 = 0;
	let pen: Vec2 = vec2(0.0, 0.0);
	let start: Vec2 = pen;
	let reopen: boolean = false;
	for (let vi: int32 = d.verbStart; vi < d.verbEnd; vi++) {
		const verb: PathVerb = p.verbs[vi] as PathVerb;
		if (reopen && drawsSegment(verb)) {
			flat.points.push(start);
			reopen = false;
		}
		match (verb) {
			PathVerb.Move => {
				reopen = false;
				closeLoop(flat, loopStart);
				loopStart = flat.points.length as int32;
				pen = pointAt(p, at);
				start = pen;
				flat.points.push(pen);
			},
			PathVerb.Line => {
				pen = pointAt(p, at);
				flat.points.push(pen);
			},
			PathVerb.Quad => {
				const c: Vec2 = pointAt(p, at);
				const end: Vec2 = pointAt(p, at + 2);
				const n: int32 = quadSegments(pen, c, end, tolerance);
				for (let i: int32 = 1; i <= n; i++) {
					flat.points.push(quadAt(pen, c, end, (i as float32) / (n as float32)));
				}
				pen = end;
			},
			PathVerb.Cubic => {
				const c1: Vec2 = pointAt(p, at);
				const c2: Vec2 = pointAt(p, at + 2);
				const end: Vec2 = pointAt(p, at + 4);
				const n: int32 = cubicSegments(pen, c1, c2, end, tolerance);
				for (let i: int32 = 1; i <= n; i++) {
					flat.points.push(cubicAt(pen, c1, c2, end, (i as float32) / (n as float32)));
				}
				pen = end;
			},
			PathVerb.Close => {
				closeLoop(flat, loopStart);
				loopStart = flat.points.length as int32;
				pen = start;
				reopen = true;
			},
		}
		at += pointCount(verb) * 2;
	}
	closeLoop(flat, loopStart);
	return flat;
}

// Each draw's contours as point loops within `tolerance` local pixels of the curves; a stroke
// draw gives the outline its nonzero fill covers.
export function flatten(this p: Picture, tolerance: float32): FlatDraw[] {
	const out: FlatDraw[] = [];
	for (const d of p.draws) {
		const style: StrokeStyle | null = d.stroke;
		const flat: FlatDraw = style != null
			? strokeDraw(p, d, style, tolerance)
			: fillDraw(p, d, tolerance);
		if ((flat.loopEnds.length as int32) > 0) { out.push(flat); }
	}
	return out;
}
