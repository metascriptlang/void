import { Vec2, Color, Transform2D } from "../types";
import { GRADIENT_MAX_STOPS } from "../displayList";
import { FillRule } from "../fillTessellator";
import { floatBits } from "../floatBits";
import { PathVerb, StrokeStyle, checkDashes } from "../stroke";
import { PaintKind, Paint, IDENTITY, unitFocal } from "./paint";
import { FNV_OFFSET, mix, mixColor, mixMatrix } from "./hash";
import { stop } from "../stop";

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
	// The colour a mask of the whole picture is tinted with, or null when its draws differ in
	// colour. Over one draw it carries the draw's alpha; over several it is opaque and the mask
	// holds theirs.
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
	stop(`PictureRecorder.${call}: ${what}`);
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
	if ((r.verbs.length as int32) == r.drawVerbStart) {
		refuse(call, "the path has no moveTo to start from");
	}
}

export function lineTo(this r: PictureRecorder, x: float32, y: float32): void {
	needsStart(r, "lineTo");
	r.verbs.push(PathVerb.Line as int32);
	point(r, x, y);
}

export function quadTo(
	this r: PictureRecorder, x1: float32, y1: float32, x: float32, y: float32,
): void {
	needsStart(r, "quadTo");
	r.verbs.push(PathVerb.Quad as int32);
	point(r, x1, y1);
	point(r, x, y);
}

export function cubicTo(
	this r: PictureRecorder, x1: float32, y1: float32, x2: float32, y2: float32,
	x: float32, y: float32,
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
	if (
		!finite(m.a) || !finite(m.b) || !finite(m.c) || !finite(m.d) ||
		!finite(m.tx) || !finite(m.ty)
	) {
		refuse("drawPath", `the ${what} gradient's matrix must be finite`);
	}
}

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
		if (!finite(g)) {
			refuse("drawPath", `the ${what} gradient's geometry must be finite, got ${g}`);
		}
	}
	let previous: float32 = 0.0;
	for (const stop of paint.stops) {
		if (!(stop.offset >= previous) || !(stop.offset <= 1.0)) {
			refuse(
				"drawPath",
				`a ${what} gradient's stop offsets must rise within 0 to 1, ` +
				`got ${stop.offset} after ${previous}`,
			);
		}
		previous = stop.offset;
	}
	if (paint.kind == PaintKind.Radial) {
		const r: float32 = paint.geometry[2];
		if (!(r >= 0.0)) {
			refuse("drawPath", `a ${what} radial gradient's radius must not be negative, got ${r}`);
		}
		const focal: Vec2 = unitFocal(paint.geometry);
		if (r > 0.0 && !(focal.x * focal.x + focal.y * focal.y < 1.0)) {
			refuse(
				"drawPath",
				`a ${what} radial gradient's focal point must lie inside its circle ` +
				"(two-point conical is not built)",
			);
		}
	}
}

function checkStyle(style: StrokeStyle): void {
	if (!(style.width >= 0.0) || !Number.isFinite(style.width)) {
		refuse("drawPath", `a stroke width must be finite and not negative, got ${style.width}`);
	}
	if (!(style.miterLimit >= 0.0) || !Number.isFinite(style.miterLimit)) {
		refuse(
			"drawPath", `a miter limit must be finite and not negative, got ${style.miterLimit}`,
		);
	}
	if (!Number.isFinite(style.dashOffset)) {
		refuse("drawPath", `a dash offset must be finite, got ${style.dashOffset}`);
	}
	if ((style.dashes.length as int32) > 0) { checkDashes(style.dashes); }
}

// Fills, then strokes, the current path and starts a new one.
export function drawPath(
	this r: PictureRecorder, fill: Paint | null, stroke: Paint | null, rule: FillRule,
	style: StrokeStyle,
): void {
	open(r, "drawPath");
	const hasPath: boolean = (r.verbs.length as int32) > r.drawVerbStart;
	if (fill != null) {
		checkPaint(fill, "fill");
		if (hasPath) {
			r.draws.push({
				verbStart: r.drawVerbStart, verbEnd: r.verbs.length as int32,
				pointStart: r.drawPointStart, paint: fill, rule: rule, stroke: null,
				matrix: r.matrix,
			});
		}
	}
	if (stroke != null) {
		checkPaint(stroke, "stroke");
		checkStyle(style);
		if (hasPath && style.width > 0.0) {
			r.draws.push({
				verbStart: r.drawVerbStart, verbEnd: r.verbs.length as int32,
				pointStart: r.drawPointStart, paint: stroke, rule: FillRule.NonZero,
				stroke: { ...style, dashes: [...style.dashes] }, matrix: r.matrix,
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

function oneTint(draws: Readonly<Span<PictureDraw>>): Color | null {
	if (draws.length == 0) { return null; }
	const first: Color = draws[0].paint.color;
	for (const d of draws) {
		const c: Color = d.paint.color;
		if (d.paint.kind != PaintKind.Solid || c.r != first.r || c.g != first.g || c.b != first.b) {
			return null;
		}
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
			for (const stop of d.paint.stops) {
				h = mixColor(mix(h, floatBits(stop.offset)), stop.color);
			}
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
