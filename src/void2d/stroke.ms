// Stroking a path into the outline a nonzero fill covers, dashing first: a port of Skia's
// SkPathStroker (SkStroke.cpp), its joiners and cappers (SkStrokerPriv.cpp) and
// SkDashPath::InternalFilter over SkContourMeasure (SkDashPath.cpp), all at skia 174a47f9c9f5.
// Curves are sampled as Impeller's StrokePathSegmentReceiver::RecordCurve does
// (impeller/entity/geometry/stroke_path_geometry.cc @6c7c938f161e): round joins between samples,
// the curve's own tangent at both ends, and a tolerance divided by max(1, half the width).

import { Vec2, vec2 } from "./types";

export enum PathVerb {
	Move,
	Line,
	Quad,
	Cubic,
	Close,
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

// A path in one space: each verb takes its points from `pts` in order (Move and Line one, Quad
// two, Cubic three, Close none).
export interface Path {
	verbs: int32[];
	pts: Vec2[];
}

export interface Loops {
	points: Vec2[];
	loopEnds: int32[];
}

const NEARLY_ZERO: float32 = 1.0 / 4096.0;
const MAX_DASH_COUNT: float32 = 1000000.0;
const PI: float32 = 3.14159265;

// Wang's bound on the segments that keep a curve within `tolerance` of its chords
// (lyon_geom 2b484f04, quadratic_bezier.rs and cubic_bezier.rs flattened_segments_wang).
export function wangSegments(l: float32, tolerance: float32): int32 {
	const err4: float32 = l / (64.0 * tolerance * tolerance);
	const n: float32 = Math.ceil(Math.sqrt(Math.sqrt(err4))) as float32;
	return n < 1.0 ? 1 : n as int32;
}

export function quadSegments(p0: Vec2, p1: Vec2, p2: Vec2, tolerance: float32): int32 {
	const lx: float32 = (p0.x - 2.0 * p1.x + p2.x) * 2.0;
	const ly: float32 = (p0.y - 2.0 * p1.y + p2.y) * 2.0;
	return wangSegments(lx * lx + ly * ly, tolerance);
}

export function cubicSegments(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, tolerance: float32): int32 {
	const v1x: float32 = (p0.x - 2.0 * p1.x + p2.x) * 6.0;
	const v1y: float32 = (p0.y - 2.0 * p1.y + p2.y) * 6.0;
	const v2x: float32 = (p1.x - 2.0 * p2.x + p3.x) * 6.0;
	const v2y: float32 = (p1.y - 2.0 * p2.y + p3.y) * 6.0;
	return wangSegments(Math.max(v1x * v1x + v1y * v1y, v2x * v2x + v2y * v2y) as float32, tolerance);
}

export function quadAt(p0: Vec2, p1: Vec2, p2: Vec2, t: float32): Vec2 {
	const u: float32 = 1.0 - t;
	return vec2(u * u * p0.x + 2.0 * u * t * p1.x + t * t * p2.x, u * u * p0.y + 2.0 * u * t * p1.y + t * t * p2.y);
}

export function cubicAt(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, t: float32): Vec2 {
	const u: float32 = 1.0 - t;
	return vec2(
		u * u * u * p0.x + 3.0 * u * u * t * p1.x + 3.0 * u * t * t * p2.x + t * t * t * p3.x,
		u * u * u * p0.y + 3.0 * u * u * t * p1.y + 3.0 * u * t * t * p2.y + t * t * t * p3.y,
	);
}

function add(a: Vec2, b: Vec2): Vec2 { return vec2(a.x + b.x, a.y + b.y); }
function sub(a: Vec2, b: Vec2): Vec2 { return vec2(a.x - b.x, a.y - b.y); }
function scale(a: Vec2, s: float32): Vec2 { return vec2(a.x * s, a.y * s); }
function dot(a: Vec2, b: Vec2): float32 { return a.x * b.x + a.y * b.y; }
function lerp(a: Vec2, b: Vec2, t: float32): Vec2 { return vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t); }
function same(a: Vec2, b: Vec2): boolean { return a.x == b.x && a.y == b.y; }
function length(a: Vec2): float32 { return Math.sqrt(a.x * a.x + a.y * a.y) as float32; }

// SkPoint::setNormalize then SkPointPriv::RotateCCW; null where the vector cannot be normalized.
function unitNormal(v: Vec2): Vec2 | null {
	const l: float32 = length(v);
	if (!(l > 0.0) || !Number.isFinite(l)) { return null; }
	return vec2(v.y / l, -v.x / l);
}

function rotate(v: Vec2, angle: float32): Vec2 {
	const c: float32 = Math.cos(angle) as float32;
	const s: float32 = Math.sin(angle) as float32;
	return vec2(v.x * c - v.y * s, v.x * s + v.y * c);
}

function strokeRefuse(what: string): never {
	console.log(`void2d: stroke: ${what}`);
	unreachable;
}

// ---- SkPathStroker over lines, with Impeller's curve sampling ----

interface Stroker {
	radius: float32;
	invMiterLimit: float32;
	join: StrokeJoin;
	cap: StrokeCap;
	tolerance: float32;
	arcStep: float32;
	outer: Vec2[];
	inner: Vec2[];
	out: Loops;
	firstNormal: Vec2;
	firstUnitNormal: Vec2;
	prevNormal: Vec2;
	prevUnitNormal: Vec2;
	firstPt: Vec2;
	prevPt: Vec2;
	firstOuterPt: Vec2;
	segmentCount: int32;
	prevIsLine: boolean;
	joinCompleted: boolean;
}

function isClockwise(before: Vec2, after: Vec2): boolean {
	return before.x * after.y > before.y * after.x;
}

function setLast(side: Vec2[], p: Vec2): void {
	side[(side.length as int32) - 1] = p;
}

// The points of an arc of `sweep` radians around `pivot` from `pivot + from`, the first left out
// and the last given as `end`, as many as keep every chord within the tolerance (Impeller counts
// a round join's steps from the device radius, Tessellator::GetTrigsForDeviceRadius).
function arcTo(s: Stroker, side: Vec2[], pivot: Vec2, from: Vec2, sweep: float32, end: Vec2): void {
	const turn: float32 = sweep < 0.0 ? -sweep : sweep;
	const n: int32 = Math.max(1.0, Math.ceil((turn / s.arcStep) as float64)) as int32;
	for (let i: int32 = 1; i < n; i++) {
		side.push(add(pivot, rotate(from, sweep * (i as float32) / (n as float32))));
	}
	side.push(end);
}

function sweepOf(before: Vec2, after: Vec2, clockwise: boolean): float32 {
	const d: float32 = Math.min(1.0, Math.max(-1.0, dot(before, after))) as float32;
	const angle: float32 = Math.acos(d) as float32;
	return clockwise ? angle : -angle;
}

function handleInnerJoin(inner: Vec2[], pivot: Vec2, after: Vec2): void {
	inner.push(pivot);
	inner.push(sub(pivot, after));
}

function nearlyLine(d: float32): boolean { return d >= 0.0 && 1.0 - d <= NEARLY_ZERO; }
function nearly180(d: float32): boolean { return d < 0.0 && 1.0 + d <= NEARLY_ZERO; }

function bluntJoin(s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2): void {
	let outer: Vec2[] = s.outer;
	let inner: Vec2[] = s.inner;
	let after: Vec2 = scale(afterUnit, s.radius);
	if (!isClockwise(beforeUnit, afterUnit)) {
		outer = s.inner;
		inner = s.outer;
		after = scale(after, -1.0);
	}
	outer.push(add(pivot, after));
	handleInnerJoin(inner, pivot, after);
}

function roundJoin(s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2): void {
	if (nearlyLine(dot(beforeUnit, afterUnit))) { return; }
	let outer: Vec2[] = s.outer;
	let inner: Vec2[] = s.inner;
	let before: Vec2 = beforeUnit;
	let after: Vec2 = afterUnit;
	const clockwise: boolean = isClockwise(before, after);
	if (!clockwise) {
		outer = s.inner;
		inner = s.outer;
		before = scale(before, -1.0);
		after = scale(after, -1.0);
	}
	const end: Vec2 = add(pivot, scale(after, s.radius));
	arcTo(s, outer, pivot, scale(before, s.radius), sweepOf(before, after, clockwise), end);
	handleInnerJoin(inner, pivot, scale(after, s.radius));
}

function miterJoin(
	s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2, prevIsLine: boolean, currIsLineIn: boolean,
): void {
	const dotProd: float32 = dot(beforeUnit, afterUnit);
	if (nearlyLine(dotProd)) { return; }
	let currIsLine: boolean = currIsLineIn;
	let outer: Vec2[] = s.outer;
	let inner: Vec2[] = s.inner;
	let before: Vec2 = beforeUnit;
	let after: Vec2 = afterUnit;
	let blunt: boolean = nearly180(dotProd);
	if (blunt) {
		currIsLine = false;
	} else {
		const ccw: boolean = !isClockwise(before, after);
		if (ccw) {
			outer = s.inner;
			inner = s.outer;
			before = scale(before, -1.0);
			after = scale(after, -1.0);
		}
		let mid: Vec2 = vec2(0.0, 0.0);
		let miter: boolean = true;
		if (dotProd == 0.0 && s.invMiterLimit <= 0.707106781) {
			mid = scale(add(before, after), s.radius);
		} else {
			const sinHalfAngle: float32 = Math.sqrt((1.0 + dotProd) / 2.0) as float32;
			if (sinHalfAngle < s.invMiterLimit) {
				currIsLine = false;
				miter = false;
			} else {
				mid = dotProd < 0.0 ? vec2(after.y - before.y, before.x - after.x) : add(before, after);
				if (dotProd < 0.0 && ccw) { mid = scale(mid, -1.0); }
				mid = scale(mid, s.radius / sinHalfAngle / length(mid));
			}
		}
		if (miter) {
			if (prevIsLine) { setLast(outer, add(pivot, mid)); } else { outer.push(add(pivot, mid)); }
		}
	}
	const afterScaled: Vec2 = scale(after, s.radius);
	if (!currIsLine) { outer.push(add(pivot, afterScaled)); }
	handleInnerJoin(inner, pivot, afterScaled);
}

function joiner(s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2, prevIsLine: boolean, currIsLine: boolean): void {
	if (s.join == StrokeJoin.Miter) {
		miterJoin(s, beforeUnit, pivot, afterUnit, prevIsLine, currIsLine);
	} else if (s.join == StrokeJoin.Round) {
		roundJoin(s, beforeUnit, pivot, afterUnit);
	} else {
		bluntJoin(s, beforeUnit, pivot, afterUnit);
	}
}

function capper(s: Stroker, pivot: Vec2, normal: Vec2, stop: Vec2, extendLastPt: boolean): void {
	const parallel: Vec2 = vec2(-normal.y, normal.x);
	if (s.cap == StrokeCap.Butt) {
		s.outer.push(stop);
	} else if (s.cap == StrokeCap.Round) {
		arcTo(s, s.outer, pivot, normal, PI, stop);
	} else if (extendLastPt) {
		setLast(s.outer, add(add(pivot, normal), parallel));
		s.outer.push(add(sub(pivot, normal), parallel));
	} else {
		s.outer.push(add(add(pivot, normal), parallel));
		s.outer.push(add(sub(pivot, normal), parallel));
		s.outer.push(stop);
	}
}

function emitLoop(out: Loops, pts: Vec2[]): void {
	const start: int32 = out.points.length as int32;
	for (const p of pts) {
		const n: int32 = out.points.length as int32;
		if (n > start && same(out.points[n - 1], p)) { continue; }
		out.points.push(p);
	}
	while ((out.points.length as int32) - start > 1 && same(out.points[(out.points.length as int32) - 1], out.points[start])) {
		out.points.pop();
	}
	if ((out.points.length as int32) - start < 3) {
		while ((out.points.length as int32) > start) { out.points.pop(); }
		return;
	}
	out.loopEnds.push(out.points.length as int32);
}

// SkPathStroker::preJoinTo with the segment's unit normal already known, null where it has none.
function preJoin(s: Stroker, unit: Vec2 | null, currIsLine: boolean): boolean {
	let u: Vec2 = vec2(1.0, 0.0);
	if (unit == null) {
		if (s.cap == StrokeCap.Butt) { return false; }
	} else {
		u = unit;
	}
	const normal: Vec2 = scale(u, s.radius);
	if (s.segmentCount == 0) {
		s.firstNormal = normal;
		s.firstUnitNormal = u;
		s.firstOuterPt = add(s.prevPt, normal);
		s.outer.push(s.firstOuterPt);
		s.inner.push(sub(s.prevPt, normal));
	} else {
		joiner(s, s.prevUnitNormal, s.prevPt, u, s.prevIsLine, currIsLine);
	}
	s.prevIsLine = currIsLine;
	return true;
}

function postJoin(s: Stroker, curr: Vec2, unit: Vec2): void {
	s.joinCompleted = true;
	s.prevPt = curr;
	s.prevUnitNormal = unit;
	s.prevNormal = scale(unit, s.radius);
	s.segmentCount += 1;
}

function finishContour(s: Stroker, close: boolean, currIsLine: boolean): void {
	if (s.segmentCount > 0) {
		if (close) {
			joiner(s, s.prevUnitNormal, s.prevPt, s.firstUnitNormal, s.prevIsLine, currIsLine);
			emitLoop(s.out, s.outer);
			const reversed: Vec2[] = [];
			for (let i: int32 = (s.inner.length as int32) - 1; i >= 0; i--) { reversed.push(s.inner[i]); }
			emitLoop(s.out, reversed);
		} else {
			const innerLast: Vec2 = s.inner[(s.inner.length as int32) - 1];
			capper(s, s.prevPt, s.prevNormal, innerLast, currIsLine);
			for (let i: int32 = (s.inner.length as int32) - 2; i >= 0; i--) { s.outer.push(s.inner[i]); }
			capper(s, s.firstPt, scale(s.firstNormal, -1.0), s.firstOuterPt, s.prevIsLine);
			emitLoop(s.out, s.outer);
		}
	}
	s.outer = [];
	s.inner = [];
	s.segmentCount = -1;
}

function moveTo(s: Stroker, p: Vec2): void {
	if (s.segmentCount > 0) { finishContour(s, false, false); }
	s.segmentCount = 0;
	s.firstPt = p;
	s.prevPt = p;
	s.joinCompleted = false;
}

function lineTo(s: Stroker, curr: Vec2, laterTangent: boolean): void {
	const teeny: boolean = Math.abs(s.prevPt.x - curr.x) <= NEARLY_ZERO * s.tolerance
		&& Math.abs(s.prevPt.y - curr.y) <= NEARLY_ZERO * s.tolerance;
	if (s.cap == StrokeCap.Butt && teeny) { return; }
	if (teeny && (s.joinCompleted || laterTangent)) { return; }
	const unit: Vec2 | null = unitNormal(sub(curr, s.prevPt));
	if (!preJoin(s, unit, true)) { return; }
	const u: Vec2 = unit != null ? unit : vec2(1.0, 0.0);
	const normal: Vec2 = scale(u, s.radius);
	s.outer.push(add(curr, normal));
	s.inner.push(sub(curr, normal));
	postJoin(s, curr, u);
}

// Impeller's RecordCurve and RecordCurveSegment inside SkPathStroker: `ctrl` holds the curve's
// points after its start (two for a quad, three for a cubic).
function curveTo(s: Stroker, ctrl: Vec2[], laterTangent: boolean): void {
	const p0: Vec2 = s.prevPt;
	const last: int32 = (ctrl.length as int32) - 1;
	const end: Vec2 = ctrl[last];
	let startDir: Vec2 | null = null;
	for (const c of ctrl) {
		if (!same(c, p0)) { startDir = sub(c, p0); break; }
	}
	let endDir: Vec2 | null = null;
	for (let i: int32 = last - 1; i >= -1; i--) {
		const c: Vec2 = i >= 0 ? ctrl[i] : p0;
		if (!same(c, end)) { endDir = sub(end, c); break; }
	}
	if (startDir == null || endDir == null) {
		lineTo(s, end, laterTangent);
		return;
	}
	const startUnit: Vec2 | null = unitNormal(startDir);
	const endUnit: Vec2 | null = unitNormal(endDir);
	if (startUnit == null || endUnit == null) {
		lineTo(s, end, laterTangent);
		return;
	}
	if (!preJoin(s, startUnit, false)) { return; }
	const curveTolerance: float32 = s.tolerance / (s.radius > 1.0 ? s.radius : 1.0);
	const count: int32 = last == 1
		? quadSegments(p0, ctrl[0], end, curveTolerance)
		: cubicSegments(p0, ctrl[0], ctrl[1], end, curveTolerance);
	const aligned: float32 = Math.cos(s.arcStep as float64) as float32;
	let prev: Vec2 = p0;
	let prevUnit: Vec2 = startUnit;
	for (let i: int32 = 1; i <= count; i++) {
		const t: float32 = (i as float32) / (count as float32);
		const cur: Vec2 = i == count ? end : (last == 1 ? quadAt(p0, ctrl[0], end, t) : cubicAt(p0, ctrl[0], ctrl[1], end, t));
		let curUnit: Vec2 = prevUnit;
		if (i == count) {
			curUnit = endUnit;
		} else {
			const chord: Vec2 | null = unitNormal(sub(cur, prev));
			if (chord != null) { curUnit = chord; }
		}
		if (dot(prevUnit, curUnit) < aligned) {
			s.outer.push(add(cur, scale(prevUnit, s.radius)));
			s.inner.push(sub(cur, scale(prevUnit, s.radius)));
			roundJoin(s, prevUnit, cur, curUnit);
		}
		s.outer.push(add(cur, scale(curUnit, s.radius)));
		s.inner.push(sub(cur, scale(curUnit, s.radius)));
		prev = cur;
		prevUnit = curUnit;
	}
	postJoin(s, end, endUnit);
}

function pointCount(verb: int32): int32 {
	if (verb == PathVerb.Close as int32) { return 0; }
	if (verb == PathVerb.Quad as int32) { return 2; }
	if (verb == PathVerb.Cubic as int32) { return 3; }
	return 1;
}

// has_valid_tangent: a later segment of this contour has a length.
function hasLaterTangent(path: Path, verbIndex: int32, pointIndex: int32, from: Vec2): boolean {
	let at: int32 = pointIndex;
	for (let vi: int32 = verbIndex; vi < (path.verbs.length as int32); vi++) {
		const verb: int32 = path.verbs[vi];
		if (verb == PathVerb.Move as int32 || verb == PathVerb.Close as int32) { return false; }
		const n: int32 = pointCount(verb);
		for (let k: int32 = 0; k < n; k++) {
			if (!same(path.pts[at + k], from)) { return true; }
		}
		at += n;
	}
	return false;
}

function isZeroLength(side: Vec2[]): boolean {
	for (const p of side) {
		if (!same(p, side[0])) { return false; }
	}
	return true;
}

// SkStroke::strokePath: the outline of `path` stroked with `style`, every chord and arc within
// `tolerance` of the true outline, as loops a nonzero fill covers.
export function strokePath(path: Path, style: StrokeStyle, tolerance: float32): Loops {
	const out: Loops = { points: [], loopEnds: [] };
	const radius: float32 = style.width / 2.0;
	if (!(radius > 0.0)) { return out; }
	let join: StrokeJoin = style.join;
	let invMiterLimit: float32 = 0.0;
	if (join == StrokeJoin.Miter) {
		if (style.miterLimit <= 1.0) { join = StrokeJoin.Bevel; } else { invMiterLimit = 1.0 / style.miterLimit; }
	}
	const ratio: float32 = tolerance >= radius ? 0.0 : 1.0 - tolerance / radius;
	const turnPerTolerance: float32 = 2.0 * (Math.acos(ratio as float64) as float32);
	const arcStep: float32 = tolerance >= radius || turnPerTolerance > PI / 2.0 ? PI / 2.0 : turnPerTolerance;
	const origin: Vec2 = vec2(0.0, 0.0);
	const s: Stroker = {
		radius: radius, invMiterLimit: invMiterLimit, join: join, cap: style.cap, tolerance: tolerance,
		arcStep: arcStep, outer: [], inner: [], out: out, firstNormal: origin, firstUnitNormal: origin,
		prevNormal: origin, prevUnitNormal: origin, firstPt: origin, prevPt: origin, firstOuterPt: origin,
		segmentCount: -1, prevIsLine: false, joinCompleted: false,
	};
	let lastIsLine: boolean = false;
	let at: int32 = 0;
	for (let vi: int32 = 0; vi < (path.verbs.length as int32); vi++) {
		const verb: int32 = path.verbs[vi];
		if (verb == PathVerb.Move as int32) {
			moveTo(s, path.pts[at]);
			lastIsLine = false;
		} else if (verb == PathVerb.Line as int32) {
			lineTo(s, path.pts[at], hasLaterTangent(path, vi + 1, at + 1, path.pts[at]));
			lastIsLine = true;
		} else if (verb == PathVerb.Quad as int32 || verb == PathVerb.Cubic as int32) {
			const ctrl: Vec2[] = [];
			for (let k: int32 = 0; k < pointCount(verb); k++) { ctrl.push(path.pts[at + k]); }
			const end: Vec2 = ctrl[(ctrl.length as int32) - 1];
			curveTo(s, ctrl, hasLaterTangent(path, vi + 1, at + pointCount(verb), end));
			lastIsLine = false;
		} else {
			let zeroLength: boolean = false;
			if (s.cap != StrokeCap.Butt) {
				if (s.segmentCount == 0) {
					lineTo(s, s.firstPt, false);
					zeroLength = true;
				} else if (isZeroLength(s.inner) && isZeroLength(s.outer)) {
					zeroLength = true;
				}
			}
			if (zeroLength) {
				lastIsLine = true;
			} else {
				finishContour(s, true, lastIsLine);
			}
		}
		at += pointCount(verb);
	}
	finishContour(s, false, lastIsLine);
	return out;
}

// ---- SkContourMeasure and SkDashPath ----

struct MeasureSegment {
	distance: float32;
	verb: int32;
	point: int32;
	t: float32;
}

interface Contour {
	segments: MeasureSegment[];
	length: float32;
	closed: boolean;
}

function segmentPoint(path: Path, verb: int32, point: int32, t: float32): Vec2 {
	const v: int32 = path.verbs[verb];
	const p0: Vec2 = path.pts[point - 1];
	if (v == PathVerb.Line as int32) { return t == 1.0 ? path.pts[point] : lerp(p0, path.pts[point], t); }
	if (v == PathVerb.Quad as int32) { return quadAt(p0, path.pts[point], path.pts[point + 1], t); }
	return cubicAt(p0, path.pts[point], path.pts[point + 1], path.pts[point + 2], t);
}

// The contours of `path` with the arc length at the end of each measured piece; a contour of no
// length is dropped, as SkContourMeasureIter does.
function measure(path: Path, tolerance: float32): Contour[] {
	const out: Contour[] = [];
	let current: Contour = { segments: [], length: 0.0, closed: false };
	let at: int32 = 0;
	for (let vi: int32 = 0; vi < (path.verbs.length as int32); vi++) {
		const verb: int32 = path.verbs[vi];
		if (verb == PathVerb.Move as int32) {
			if (current.length > 0.0) { out.push(current); }
			current = { segments: [], length: 0.0, closed: false };
		} else if (verb == PathVerb.Close as int32) {
			current.closed = true;
		} else {
			const p0: Vec2 = path.pts[at - 1];
			let n: int32 = 1;
			if (verb == PathVerb.Quad as int32) { n = quadSegments(p0, path.pts[at], path.pts[at + 1], tolerance); }
			if (verb == PathVerb.Cubic as int32) {
				n = cubicSegments(p0, path.pts[at], path.pts[at + 1], path.pts[at + 2], tolerance);
			}
			let prev: Vec2 = p0;
			for (let i: int32 = 1; i <= n; i++) {
				const t: float32 = (i as float32) / (n as float32);
				const p: Vec2 = segmentPoint(path, vi, at, t);
				const d: float32 = current.length + length(sub(p, prev));
				if (d > current.length) {
					current.segments.push({ distance: d, verb: vi, point: at, t: t });
					current.length = d;
				}
				prev = p;
			}
		}
		at += pointCount(verb);
	}
	if (current.length > 0.0) { out.push(current); }
	return out;
}

// SkContourMeasure::distanceToSegment: the segment holding `d` and the curve parameter there.
function locate(c: Contour, d: float32): [int32, float32] {
	let i: int32 = 0;
	while (i < (c.segments.length as int32) - 1 && c.segments[i].distance < d) { i++; }
	const seg: MeasureSegment = c.segments[i];
	let startD: float32 = 0.0;
	let startT: float32 = 0.0;
	if (i > 0) {
		startD = c.segments[i - 1].distance;
		if (c.segments[i - 1].verb == seg.verb) { startT = c.segments[i - 1].t; }
	}
	const t: float32 = startT + (seg.t - startT) * (d - startD) / (seg.distance - startD);
	return [i, t];
}

// De Casteljau split of a quad or cubic to its [t0, t1] piece, given with its start.
function chop(pts: Vec2[], t0: float32, t1: float32): Vec2[] {
	let p: Vec2[] = pts;
	if (t1 < 1.0) {
		p = splitLeft(p, t1);
	}
	if (t0 > 0.0) {
		p = splitRight(p, t1 < 1.0 ? t0 / t1 : t0);
	}
	return p;
}

function splitLeft(p: Vec2[], t: float32): Vec2[] {
	if ((p.length as int32) == 3) {
		const a: Vec2 = lerp(p[0], p[1], t);
		const b: Vec2 = lerp(p[1], p[2], t);
		return [p[0], a, lerp(a, b, t)];
	}
	const a: Vec2 = lerp(p[0], p[1], t);
	const b: Vec2 = lerp(p[1], p[2], t);
	const c: Vec2 = lerp(p[2], p[3], t);
	const ab: Vec2 = lerp(a, b, t);
	const bc: Vec2 = lerp(b, c, t);
	return [p[0], a, ab, lerp(ab, bc, t)];
}

function splitRight(p: Vec2[], t: float32): Vec2[] {
	if ((p.length as int32) == 3) {
		const a: Vec2 = lerp(p[0], p[1], t);
		const b: Vec2 = lerp(p[1], p[2], t);
		return [lerp(a, b, t), b, p[2]];
	}
	const a: Vec2 = lerp(p[0], p[1], t);
	const b: Vec2 = lerp(p[1], p[2], t);
	const c: Vec2 = lerp(p[2], p[3], t);
	const ab: Vec2 = lerp(a, b, t);
	const bc: Vec2 = lerp(b, c, t);
	return [lerp(ab, bc, t), bc, c, p[3]];
}

// SkContourMeasure_segTo.
function segTo(path: Path, verb: int32, point: int32, t0: float32, t1: float32, dst: Path): void {
	if (t0 == t1) {
		if ((dst.pts.length as int32) > 0) {
			dst.verbs.push(PathVerb.Line as int32);
			dst.pts.push(dst.pts[(dst.pts.length as int32) - 1]);
		}
		return;
	}
	const v: int32 = path.verbs[verb];
	if (v == PathVerb.Line as int32) {
		dst.verbs.push(PathVerb.Line as int32);
		dst.pts.push(segmentPoint(path, verb, point, t1));
		return;
	}
	const whole: Vec2[] = [path.pts[point - 1]];
	for (let k: int32 = 0; k < pointCount(v); k++) { whole.push(path.pts[point + k]); }
	const piece: Vec2[] = t0 == 0.0 && t1 == 1.0 ? whole : chop(whole, t0, t1);
	dst.verbs.push(v);
	for (let k: int32 = 1; k < (piece.length as int32); k++) { dst.pts.push(piece[k]); }
}

// SkContourMeasure::getSegment.
function getSegment(path: Path, c: Contour, startIn: float32, stopIn: float32, startWithMoveTo: boolean, dst: Path): void {
	const startD: float32 = startIn < 0.0 ? 0.0 : startIn;
	const stopD: float32 = stopIn > c.length ? c.length : stopIn;
	if (!(startD <= stopD) || (c.segments.length as int32) == 0) { return; }
	const [si, startT] = locate(c, startD);
	const [ei, stopT] = locate(c, stopD);
	const first: MeasureSegment = c.segments[si];
	const stop: MeasureSegment = c.segments[ei];
	if (startWithMoveTo) {
		dst.verbs.push(PathVerb.Move as int32);
		dst.pts.push(segmentPoint(path, first.verb, first.point, startT));
	}
	if (first.verb == stop.verb) {
		segTo(path, first.verb, first.point, startT, stopT, dst);
		return;
	}
	segTo(path, first.verb, first.point, startT, 1.0, dst);
	let verb: int32 = first.verb;
	for (let i: int32 = si + 1; i <= ei; i++) {
		const seg: MeasureSegment = c.segments[i];
		if (seg.verb == verb) { continue; }
		verb = seg.verb;
		segTo(path, seg.verb, seg.point, 0.0, seg.verb == stop.verb ? stopT : 1.0, dst);
	}
}

// SkDashPath::ValidDashPath, refused by name where Skia would quietly drop the effect.
export function checkDashes(dashes: float32[]): float32 {
	const count: int32 = dashes.length as int32;
	if (count % 2 != 0) { strokeRefuse(`a dash array needs an even count, got ${count}`); }
	let sum: float32 = 0.0;
	for (const d of dashes) {
		if (!(d >= 0.0) || !Number.isFinite(d)) { strokeRefuse(`a dash length must be finite and not negative, got ${d}`); }
		sum += d;
	}
	if (!(sum > 0.0) || !Number.isFinite(sum)) { strokeRefuse(`dash lengths must sum above zero, got ${sum}`); }
	return sum;
}

// SkDashPath::CalcDashParameters then InternalFilter, without the cull and line fast paths,
// which change no result.
export function dashPath(path: Path, dashes: float32[], offset: float32, tolerance: float32): Path {
	const intervalLength: float32 = checkDashes(dashes);
	const count: int32 = dashes.length as int32;
	let phase: float32 = offset;
	if (phase < 0.0) {
		phase = -phase;
		if (phase > intervalLength) { phase = phase % intervalLength; }
		phase = intervalLength - phase;
		if (phase == intervalLength) { phase = 0.0; }
	} else if (phase >= intervalLength) {
		phase = phase % intervalLength;
	}
	let initialIndex: int32 = 0;
	let initialLength: float32 = dashes[0];
	for (let i: int32 = 0; i < count; i++) {
		const gap: float32 = dashes[i];
		if (phase > gap || (phase == gap && gap != 0.0)) {
			phase -= gap;
		} else {
			initialIndex = i;
			initialLength = gap - phase;
			break;
		}
	}
	const dst: Path = { verbs: [], pts: [] };
	let dashCount: float32 = 0.0;
	for (const c of measure(path, tolerance)) {
		let skipFirstSegment: boolean = c.closed;
		let addedSegment: boolean = false;
		let index: int32 = initialIndex;
		dashCount += c.length * ((count / 2) as float32) / intervalLength;
		if (dashCount > MAX_DASH_COUNT) {
			strokeRefuse(`the dash pattern makes over ${MAX_DASH_COUNT} dashes (SkDashPath kMaxDashCount)`);
		}
		let distance: float64 = 0.0;
		let dlen: float64 = initialLength as float64;
		while (distance < (c.length as float64)) {
			addedSegment = false;
			if (index % 2 == 0 && !skipFirstSegment) {
				addedSegment = true;
				getSegment(path, c, distance as float32, (distance + dlen) as float32, true, dst);
			}
			distance += dlen;
			skipFirstSegment = false;
			index += 1;
			if (index == count) { index = 0; }
			dlen = dashes[index] as float64;
		}
		if (c.closed && initialIndex % 2 == 0 && initialLength >= 0.0) {
			getSegment(path, c, 0.0, initialLength, !addedSegment, dst);
		}
	}
	return dst;
}
