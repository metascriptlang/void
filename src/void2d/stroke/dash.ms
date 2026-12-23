import { Vec2 } from "../types";
import { PathVerb, Path, pointCount, strokeRefuse } from "./path";
import { quadSegments, cubicSegments, quadAt, cubicAt } from "./curve";
import { sub, lerp, length } from "./vector";

const MAX_DASH_COUNT: float32 = 1000000.0;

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
	const p0: Vec2 = path.pts[point - 1];
	const p1: Vec2 = path.pts[point];
	return match (path.verbs[verb] as PathVerb) {
		PathVerb.Line => t == 1.0 ? p1 : lerp(p0, p1, t),
		PathVerb.Quad => quadAt(p0, p1, path.pts[point + 1], t),
		PathVerb.Cubic => cubicAt(p0, p1, path.pts[point + 1], path.pts[point + 2], t),
		PathVerb.Move | PathVerb.Close =>
			strokeRefuse("a move or a close holds no point between its ends"),
	};
}

function segmentCount(path: Path, verb: PathVerb, at: int32, tolerance: float32): int32 {
	const p0: Vec2 = path.pts[at - 1];
	if (verb == PathVerb.Quad) {
		return quadSegments(p0, path.pts[at], path.pts[at + 1], tolerance);
	}
	if (verb == PathVerb.Cubic) {
		return cubicSegments(p0, path.pts[at], path.pts[at + 1], path.pts[at + 2], tolerance);
	}
	return 1;
}

// The contours of `path` with the arc length at the end of each measured piece; a contour of no
// length is dropped, as SkContourMeasureIter does.
function measure(path: Path, tolerance: float32): Contour[] {
	const out: Contour[] = [];
	let current: Contour = { segments: [], length: 0.0, closed: false };
	let at: int32 = 0;
	for (let vi: int32 = 0; vi < (path.verbs.length as int32); vi++) {
		const verb: PathVerb = path.verbs[vi] as PathVerb;
		if (verb == PathVerb.Move) {
			if (current.length > 0.0) { out.push(current); }
			current = { segments: [], length: 0.0, closed: false };
		} else if (verb == PathVerb.Close) {
			current.closed = true;
		} else {
			const n: int32 = segmentCount(path, verb, at, tolerance);
			let prev: Vec2 = path.pts[at - 1];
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
	const v: PathVerb = path.verbs[verb] as PathVerb;
	if (v == PathVerb.Line) {
		dst.verbs.push(PathVerb.Line as int32);
		dst.pts.push(segmentPoint(path, verb, point, t1));
		return;
	}
	const whole: Vec2[] = [path.pts[point - 1]];
	for (let k: int32 = 0; k < pointCount(v); k++) { whole.push(path.pts[point + k]); }
	const piece: Vec2[] = t0 == 0.0 && t1 == 1.0 ? whole : chop(whole, t0, t1);
	dst.verbs.push(v as int32);
	for (let k: int32 = 1; k < (piece.length as int32); k++) { dst.pts.push(piece[k]); }
}

// SkContourMeasure::getSegment.
function getSegment(
	path: Path, c: Contour, startIn: float32, stopIn: float32, startWithMoveTo: boolean, dst: Path,
): void {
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
		if (!(d >= 0.0) || !Number.isFinite(d)) {
			strokeRefuse(`a dash length must be finite and not negative, got ${d}`);
		}
		sum += d;
	}
	if (!(sum > 0.0) || !Number.isFinite(sum)) {
		strokeRefuse(`dash lengths must sum above zero, got ${sum}`);
	}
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
			strokeRefuse(
				`the dash pattern makes over ${MAX_DASH_COUNT} dashes (SkDashPath kMaxDashCount)`,
			);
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
