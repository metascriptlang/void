import { Vec2, vec2 } from "../types";
import {
	PathVerb, StrokeCap, StrokeJoin, StrokeStyle, Path, Loops, pointCount, drawsSegment,
} from "./path";
import { quadSegments, cubicSegments, quadAt, cubicAt } from "./curve";
import { add, sub, scale, dot, same, length, unitNormal } from "./vector";
import { PI, NEARLY_ZERO, Stroker, roundJoin, joiner, capper } from "./join";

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

// has_valid_tangent: a later segment of this contour has a length.
function hasLaterTangent(path: Path, verbIndex: int32, pointIndex: int32, from: Vec2): boolean {
	let at: int32 = pointIndex;
	for (let vi: int32 = verbIndex; vi < (path.verbs.length as int32); vi++) {
		const verb: PathVerb = path.verbs[vi] as PathVerb;
		if (!drawsSegment(verb)) { return false; }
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

// Draws a closed contour of no length as its cap's dot; false when it has a length or no dot.
function closeAsDot(s: Stroker): boolean {
	if (s.cap == StrokeCap.Butt) { return false; }
	if (s.segmentCount == 0) {
		lineTo(s, s.firstPt, false);
		return true;
	}
	return isZeroLength(s.inner) && isZeroLength(s.outer);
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
		const verb: PathVerb = path.verbs[vi] as PathVerb;
		match (verb) {
			PathVerb.Move => {
				moveTo(s, path.pts[at]);
				lastIsLine = false;
			},
			PathVerb.Line => {
				lineTo(s, path.pts[at], hasLaterTangent(path, vi + 1, at + 1, path.pts[at]));
				lastIsLine = true;
			},
			PathVerb.Quad | PathVerb.Cubic => {
				const ctrl: Vec2[] = [];
				for (let k: int32 = 0; k < pointCount(verb); k++) { ctrl.push(path.pts[at + k]); }
				const end: Vec2 = ctrl[(ctrl.length as int32) - 1];
				curveTo(s, ctrl, hasLaterTangent(path, vi + 1, at + pointCount(verb), end));
				lastIsLine = false;
			},
			PathVerb.Close => {
				if (closeAsDot(s)) {
					lastIsLine = true;
				} else {
					finishContour(s, true, lastIsLine);
				}
			},
		}
		at += pointCount(verb);
	}
	finishContour(s, false, lastIsLine);
	return out;
}
