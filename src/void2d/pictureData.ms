// A recorded vector picture: paths in node-local pixels with the paint they are drawn in, kept
// device-independent so the draw flattens it at the scale it lands on (dart:ui PictureRecorder,
// Path and Canvas.drawPath are the shape of the API).

import { Vec2, Color, Transform2D, vec2, inverse2d } from "./types";
import { GRADIENT_MAX_STOPS, GRADIENT_RAMP_FLOATS } from "./displayList";
import { FillRule } from "./fillTessellator";
import { floatBits } from "./floatBits";
import {
	PathVerb, StrokeStyle, Path, Loops, strokePath, dashPath, checkDashes, quadSegments, cubicSegments,
} from "./stroke";

export { PathVerb, StrokeCap, StrokeJoin, StrokeStyle, solidLine } from "./stroke";

export enum PaintKind {
	Solid,
	Linear,
	Radial,
}

export struct GradientStop {
	offset: float32;
	color: Color;
}

export interface Paint {
	kind: PaintKind;
	color: Color;
	matrix: Transform2D;
	geometry: float32[];
	stops: GradientStop[];
}

const IDENTITY: Transform2D = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 };
const TRANSPARENT: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };

export function solid(this typeof Paint, color: Color): Paint {
	return { kind: PaintKind.Solid, color: color, matrix: IDENTITY, geometry: [], stops: [] };
}

export function linear(
	this typeof Paint, matrix: Transform2D, x1: float32, y1: float32, x2: float32, y2: float32,
	stops: GradientStop[],
): Paint {
	return { kind: PaintKind.Linear, color: TRANSPARENT, matrix: matrix, geometry: [x1, y1, x2, y2], stops: stops };
}

export function radial(
	this typeof Paint, matrix: Transform2D, cx: float32, cy: float32, r: float32, fx: float32,
	fy: float32, stops: GradientStop[],
): Paint {
	return { kind: PaintKind.Radial, color: TRANSPARENT, matrix: matrix, geometry: [cx, cy, r, fx, fy], stops: stops };
}

// A stroke draw keeps the recorder's matrix: its width and dashes are in the space before that
// matrix, as CGContextStrokePath strokes in user space under the current CTM.
export interface PictureDraw {
	verbStart: int32;
	verbEnd: int32;
	pointStart: int32;
	paint: Paint;
	rule: FillRule;
	stroke: StrokeStyle | null;
	matrix: Transform2D;
}

export interface Picture {
	verbs: Vec<int32>;
	points: Vec<float32>;
	draws: Vec<PictureDraw>;
	hash: uint64;
	// The colour a mask of the whole picture is tinted with, or null when its draws differ in colour.
	// Over one draw it carries the draw's alpha; over several it is opaque and the mask holds theirs.
	tint: Color | null;
}

export interface PictureRecorder {
	matrix: Transform2D;
	verbs: Vec<int32>;
	points: Vec<float32>;
	draws: Vec<PictureDraw>;
	drawVerbStart: int32;
	drawPointStart: int32;
	finished: boolean;
}

export function create(this typeof PictureRecorder): PictureRecorder {
	return {
		matrix: IDENTITY, verbs: new Array(0), points: new Array(0), draws: new Array(0),
		drawVerbStart: 0, drawPointStart: 0, finished: false,
	};
}

function refuse(call: string, what: string): never {
	console.log(`void2d: PictureRecorder.${call}: ${what}`);
	unreachable;
}

function open(r: PictureRecorder, call: string): void {
	if (r.finished) { refuse(call, "the recorder already finished its picture"); }
}

function point(r: PictureRecorder, x: float32, y: float32): void {
	const m: Transform2D = r.matrix;
	r.points.push(m.a * x + m.c * y + m.tx);
	r.points.push(m.b * x + m.d * y + m.ty);
}

export function setMatrix(
	this r: PictureRecorder, a: float32, b: float32, c: float32, d: float32, e: float32, f: float32,
): void {
	open(r, "setMatrix");
	r.matrix = { a: a, b: b, c: c, d: d, tx: e, ty: f };
}

export function moveTo(this r: PictureRecorder, x: float32, y: float32): void {
	open(r, "moveTo");
	r.verbs.push(PathVerb.Move as int32);
	point(r, x, y);
}

function needsStart(r: PictureRecorder, call: string): void {
	open(r, call);
	if ((r.verbs.length as int32) == r.drawVerbStart) { refuse(call, "the path has no moveTo to start from"); }
}

export function lineTo(this r: PictureRecorder, x: float32, y: float32): void {
	needsStart(r, "lineTo");
	r.verbs.push(PathVerb.Line as int32);
	point(r, x, y);
}

export function quadTo(this r: PictureRecorder, x1: float32, y1: float32, x: float32, y: float32): void {
	needsStart(r, "quadTo");
	r.verbs.push(PathVerb.Quad as int32);
	point(r, x1, y1);
	point(r, x, y);
}

export function cubicTo(
	this r: PictureRecorder, x1: float32, y1: float32, x2: float32, y2: float32, x: float32, y: float32,
): void {
	needsStart(r, "cubicTo");
	r.verbs.push(PathVerb.Cubic as int32);
	point(r, x1, y1);
	point(r, x2, y2);
	point(r, x, y);
}

export function close(this r: PictureRecorder): void {
	needsStart(r, "close");
	r.verbs.push(PathVerb.Close as int32);
}

function finite(v: float32): boolean { return Number.isFinite(v); }

function checkMatrix(m: Transform2D, what: string): void {
	if (!finite(m.a) || !finite(m.b) || !finite(m.c) || !finite(m.d) || !finite(m.tx) || !finite(m.ty)) {
		refuse("drawPath", `the ${what} gradient's matrix must be finite`);
	}
}

function unitFocal(g: float32[]): Vec2 { return vec2((g[3] - g[0]) / g[2], (g[4] - g[1]) / g[2]); }

// SVG's own clamping of offsets and focal points (SVG 1.1 §13.2.4, §13.2.3) belongs to the caller
// that reads SVG; this API takes only what its two gradient kinds draw.
function checkPaint(paint: Paint, what: string): void {
	if (paint.kind == PaintKind.Solid) { return; }
	const n: int32 = paint.stops.length as int32;
	if (n < 1 || n > GRADIENT_MAX_STOPS) {
		refuse("drawPath", `a ${what} gradient takes 1 to ${GRADIENT_MAX_STOPS} stops, got ${n}`);
	}
	checkMatrix(paint.matrix, what);
	for (const g of paint.geometry) {
		if (!finite(g)) { refuse("drawPath", `the ${what} gradient's geometry must be finite, got ${g}`); }
	}
	let previous: float32 = 0.0;
	for (const stop of paint.stops) {
		if (!(stop.offset >= previous) || !(stop.offset <= 1.0)) {
			refuse("drawPath", `a ${what} gradient's stop offsets must rise within 0 to 1, got ${stop.offset} after ${previous}`);
		}
		previous = stop.offset;
	}
	if (paint.kind == PaintKind.Radial) {
		const r: float32 = paint.geometry[2];
		if (!(r >= 0.0)) { refuse("drawPath", `a ${what} radial gradient's radius must not be negative, got ${r}`); }
		const focal: Vec2 = unitFocal(paint.geometry);
		if (r > 0.0 && !(focal.x * focal.x + focal.y * focal.y < 1.0)) {
			refuse("drawPath", `a ${what} radial gradient's focal point must lie inside its circle (two-point conical is not built)`);
		}
	}
}

function checkStyle(style: StrokeStyle): void {
	if (!(style.width >= 0.0) || !Number.isFinite(style.width)) {
		refuse("drawPath", `a stroke width must be finite and not negative, got ${style.width}`);
	}
	if (!(style.miterLimit >= 0.0) || !Number.isFinite(style.miterLimit)) {
		refuse("drawPath", `a miter limit must be finite and not negative, got ${style.miterLimit}`);
	}
	if (!Number.isFinite(style.dashOffset)) { refuse("drawPath", `a dash offset must be finite, got ${style.dashOffset}`); }
	if ((style.dashes.length as int32) > 0) { checkDashes(style.dashes); }
}

// Fills, then strokes, the current path and starts a new one.
export function drawPath(
	this r: PictureRecorder, fill: Paint | null, stroke: Paint | null, rule: FillRule, style: StrokeStyle,
): void {
	open(r, "drawPath");
	const hasPath: boolean = (r.verbs.length as int32) > r.drawVerbStart;
	if (fill != null) {
		checkPaint(fill, "fill");
		if (hasPath) {
			r.draws.push({
				verbStart: r.drawVerbStart, verbEnd: r.verbs.length as int32, pointStart: r.drawPointStart,
				paint: fill, rule: rule, stroke: null, matrix: r.matrix,
			});
		}
	}
	if (stroke != null) {
		checkPaint(stroke, "stroke");
		checkStyle(style);
		if (hasPath && style.width > 0.0) {
			r.draws.push({
				verbStart: r.drawVerbStart, verbEnd: r.verbs.length as int32, pointStart: r.drawPointStart,
				paint: stroke, rule: FillRule.NonZero, stroke: { ...style, dashes: [...style.dashes] }, matrix: r.matrix,
			});
		}
	}
	r.drawVerbStart = r.verbs.length as int32;
	r.drawPointStart = r.points.length as int32;
}

export function pushClip(this r: PictureRecorder): void {
	refuse("pushClip", "clipping to a path is refused (8c item 4)");
}

export function pushLayer(this r: PictureRecorder, alpha: float32): void {
	refuse("pushLayer", `a group layer at alpha ${alpha} is refused (8c item 5)`);
}

const FNV_OFFSET: uint64 = 14695981039346656037;
const FNV_PRIME: uint64 = 1099511628211;

function mix(h: uint64, word: uint32): uint64 {
	return (h ^ (word as uint64)) * FNV_PRIME;
}

function mixColor(h: uint64, c: Color): uint64 {
	return mix(mix(mix(mix(h, floatBits(c.r)), floatBits(c.g)), floatBits(c.b)), floatBits(c.a));
}

function mixMatrix(h: uint64, m: Transform2D): uint64 {
	return mix(mix(mix(mix(mix(mix(h, floatBits(m.a)), floatBits(m.b)), floatBits(m.c)), floatBits(m.d)), floatBits(m.tx)), floatBits(m.ty));
}

function oneTint(draws: Readonly<Span<PictureDraw>>): Color | null {
	if (draws.length == 0) { return null; }
	const first: Color = draws[0].paint.color;
	for (const d of draws) {
		const c: Color = d.paint.color;
		if (d.paint.kind != PaintKind.Solid || c.r != first.r || c.g != first.g || c.b != first.b) { return null; }
	}
	return draws.length == 1 ? first : { ...first, a: 1.0 };
}

export function finish(this r: PictureRecorder): Picture {
	open(r, "finish");
	r.finished = true;
	let h: uint64 = FNV_OFFSET;
	for (const v of r.verbs) { h = mix(h, v as uint32); }
	for (const p of r.points) { h = mix(h, floatBits(p)); }
	for (const d of r.draws) {
		h = mix(mix(h, d.verbEnd as uint32), d.rule as uint32);
		h = mixColor(mix(h, d.paint.kind as uint32), d.paint.color);
		const gradient: boolean = d.paint.kind != PaintKind.Solid;
		if (gradient) {
			h = mixMatrix(h, d.paint.matrix);
			for (const g of d.paint.geometry) { h = mix(h, floatBits(g)); }
			for (const stop of d.paint.stops) { h = mixColor(mix(h, floatBits(stop.offset)), stop.color); }
		}
		const style: StrokeStyle | null = d.stroke;
		if (style != null) {
			h = mix(mix(mix(h, floatBits(style.width)), style.cap as uint32), style.join as uint32);
			h = mix(mix(h, floatBits(style.miterLimit)), floatBits(style.dashOffset));
			for (const dash of style.dashes) { h = mix(h, floatBits(dash)); }
		}
		if (style != null || gradient) { h = mixMatrix(h, d.matrix); }
	}
	return { verbs: r.verbs, points: r.points, draws: r.draws, hash: h, tint: oneTint(r.draws) };
}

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
