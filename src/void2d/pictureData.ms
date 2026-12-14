// A recorded vector picture: paths in node-local pixels with the paint they are drawn in, kept
// device-independent so the draw flattens it at the scale it lands on (dart:ui PictureRecorder,
// Path and Canvas.drawPath are the shape of the API).

import { Vec2, Color, Transform2D, vec2 } from "./types";
import { FillRule } from "./fillTessellator";
import { floatBits } from "./floatBits";

export enum PathVerb {
	Move,
	Line,
	Quad,
	Cubic,
	Close,
}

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

export enum StrokeCap {
	Butt,
	Round,
	Square,
}

export enum StrokeJoin {
	Miter,
	Round,
	Bevel,
}

export interface StrokeStyle {
	width: float32;
	cap: StrokeCap;
	join: StrokeJoin;
	miterLimit: float32;
	dashes: float32[];
	dashOffset: float32;
}

export function solidLine(this typeof StrokeStyle, width: float32): StrokeStyle {
	return { width: width, cap: StrokeCap.Butt, join: StrokeJoin.Miter, miterLimit: 4.0, dashes: [], dashOffset: 0.0 };
}

export interface PictureDraw {
	verbStart: int32;
	verbEnd: int32;
	pointStart: int32;
	fill: Paint;
	rule: FillRule;
}

export interface Picture {
	verbs: Vec<int32>;
	points: Vec<float32>;
	draws: Vec<PictureDraw>;
	hash: uint64;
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

// Fills, then strokes, the current path and starts a new one. Slices still to land are refused
// by name: a stroke (8c slice 2) and gradient paint (8c slice 3).
export function drawPath(
	this r: PictureRecorder, fill: Paint | null, stroke: Paint | null, rule: FillRule, style: StrokeStyle,
): void {
	open(r, "drawPath");
	if (stroke != null) { refuse("drawPath", `a stroke of width ${style.width} is not built yet (8c slice 2)`); }
	if (fill != null) {
		if (fill.kind != PaintKind.Solid) { refuse("drawPath", `${fill.kind.toString()} gradient paint is not built yet (8c slice 3)`); }
		if ((r.verbs.length as int32) > r.drawVerbStart) {
			r.draws.push({ verbStart: r.drawVerbStart, verbEnd: r.verbs.length as int32, pointStart: r.drawPointStart, fill: fill, rule: rule });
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

export function finish(this r: PictureRecorder): Picture {
	open(r, "finish");
	r.finished = true;
	let h: uint64 = FNV_OFFSET;
	for (const v of r.verbs) { h = mix(h, v as uint32); }
	for (const p of r.points) { h = mix(h, floatBits(p)); }
	for (const d of r.draws) {
		h = mix(mix(h, d.verbEnd as uint32), d.rule as uint32);
		h = mixColor(h, d.fill.color);
	}
	return { verbs: r.verbs, points: r.points, draws: r.draws, hash: h };
}

// Wang's bound on the segments that keep a curve within `tolerance` of its chords
// (lyon_geom 2b484f04, quadratic_bezier.rs and cubic_bezier.rs flattened_segments_wang).
function wangSegments(l: float32, tolerance: float32): int32 {
	const err4: float32 = l / (64.0 * tolerance * tolerance);
	const n: float32 = Math.ceil(Math.sqrt(Math.sqrt(err4))) as float32;
	return n < 1.0 ? 1 : n as int32;
}

export interface FlatDraw {
	points: Vec2[];
	loopEnds: int32[];
	color: Color;
	rule: FillRule;
}

function closeLoop(out: FlatDraw, loopStart: int32): void {
	const n: int32 = (out.points.length as int32) - loopStart;
	if (n >= 3) {
		out.loopEnds.push(out.points.length as int32);
	} else {
		while ((out.points.length as int32) > loopStart) { out.points.pop(); }
	}
}

// Each draw's contours as point loops within `tolerance` local pixels of the curves.
export function flatten(this p: Picture, tolerance: float32): FlatDraw[] {
	const out: FlatDraw[] = [];
	for (const d of p.draws) {
		const flat: FlatDraw = { points: [], loopEnds: [], color: d.fill.color, rule: d.rule };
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
				const lx: float32 = (x - 2.0 * cx + ex) * 2.0;
				const ly: float32 = (y - 2.0 * cy + ey) * 2.0;
				const n: int32 = wangSegments(lx * lx + ly * ly, tolerance);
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
				const v1x: float32 = (x - 2.0 * c1x + c2x) * 6.0;
				const v1y: float32 = (y - 2.0 * c1y + c2y) * 6.0;
				const v2x: float32 = (c1x - 2.0 * c2x + ex) * 6.0;
				const v2y: float32 = (c1y - 2.0 * c2y + ey) * 6.0;
				const l: float32 = Math.max(v1x * v1x + v1y * v1y, v2x * v2x + v2y * v2y) as float32;
				const n: int32 = wangSegments(l, tolerance);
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
