import { Vec2, vec2 } from "../types";
import { StrokeCap, StrokeJoin, Loops } from "./path";
import { add, sub, scale, dot, length, rotate } from "./vector";

export const NEARLY_ZERO: float32 = 1.0 / 4096.0;
export const PI: float32 = 3.14159265;

// ---- SkPathStroker over lines, with Impeller's curve sampling ----

export interface Stroker {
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

export function roundJoin(s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2): void {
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
	s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2, prevIsLine: boolean,
	currIsLineIn: boolean,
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
				mid = dotProd < 0.0
					? vec2(after.y - before.y, before.x - after.x)
					: add(before, after);
				if (dotProd < 0.0 && ccw) { mid = scale(mid, -1.0); }
				mid = scale(mid, s.radius / sinHalfAngle / length(mid));
			}
		}
		if (miter) {
			if (prevIsLine) {
				setLast(outer, add(pivot, mid));
			} else {
				outer.push(add(pivot, mid));
			}
		}
	}
	const afterScaled: Vec2 = scale(after, s.radius);
	if (!currIsLine) { outer.push(add(pivot, afterScaled)); }
	handleInnerJoin(inner, pivot, afterScaled);
}

export function joiner(
	s: Stroker, beforeUnit: Vec2, pivot: Vec2, afterUnit: Vec2, prevIsLine: boolean,
	currIsLine: boolean,
): void {
	if (s.join == StrokeJoin.Miter) {
		miterJoin(s, beforeUnit, pivot, afterUnit, prevIsLine, currIsLine);
	} else if (s.join == StrokeJoin.Round) {
		roundJoin(s, beforeUnit, pivot, afterUnit);
	} else {
		bluntJoin(s, beforeUnit, pivot, afterUnit);
	}
}

export function capper(
	s: Stroker, pivot: Vec2, normal: Vec2, stop: Vec2, extendLastPt: boolean,
): void {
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
