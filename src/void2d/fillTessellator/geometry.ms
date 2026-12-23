import { Vec2, vec2 } from "../types";

const MIN_POSITIVE: float32 = 1.17549435e-38;
const NEAR_SQUARED: float64 = 0.000000001;

export function fmax(a: float32, b: float32): float32 { return a > b ? a : b; }
export function fmin(a: float32, b: float32): float32 { return a < b ? a : b; }
export function fabs(a: float32): float32 { return a < 0.0 ? -a : a; }

export function slope(x: float32, y: float32): float32 { return x / fmax(y, MIN_POSITIVE); }

export function samePoint(a: Vec2, b: Vec2): boolean { return a.x == b.x && a.y == b.y; }

export function isAfter(a: Vec2, b: Vec2): boolean {
	return a.y > b.y || (a.y == b.y && a.x > b.x);
}

export function comparePositions(a: Vec2, b: Vec2): int32 {
	if (a.y > b.y) { return 1; }
	if (a.y < b.y) { return -1; }
	if (a.x > b.x) { return 1; }
	if (a.x < b.x) { return -1; }
	return 0;
}

export function isNear(a: Vec2, b: Vec2): boolean {
	const dx: float64 = (a.x as float64) - (b.x as float64);
	const dy: float64 = (a.y as float64) - (b.y as float64);
	return dx * dx + dy * dy < NEAR_SQUARED;
}

export function solveTForY(from: Vec2, to: Vec2, y: float32): float32 {
	const dy: float32 = to.y - from.y;
	if (dy == 0.0) { return 0.0; }
	return (y - from.y) / dy;
}

export function solveXForY(from: Vec2, to: Vec2, y: float32): float32 {
	const t: float32 = solveTForY(from, to, y);
	return from.x * (1.0 - t) + to.x * t;
}

export function remapTInRange(value: float32, start: float32, end: float32): float32 {
	if (end > start) { return start + value * (end - start); }
	return end + (1.0 - value) * (start - end);
}

const SMALLEST_SUBNORMAL: float64 = 1.401298464324817e-45;
const SMALLEST_NORMAL: float64 = 1.1754943508222875e-38;
const ULP_OF_ONE: float64 = 1.1920928955078125e-7;

export function nextUp(y: float32): float32 {
	if (y == 0.0) { return SMALLEST_SUBNORMAL as float32; }
	const value: float64 = y as float64;
	const size: float64 = value < 0.0 ? -value : value;
	let binade: float64 = 1.0;
	while (binade > size) { binade = binade / 2.0; }
	while (binade * 2.0 <= size) { binade = binade * 2.0; }
	let ulp: float64 = binade * ULP_OF_ONE;
	if (ulp < SMALLEST_SUBNORMAL) { ulp = SMALLEST_SUBNORMAL; }
	if (value < 0.0 && size == binade && binade > SMALLEST_NORMAL) { ulp = ulp / 2.0; }
	return (value + ulp) as float32;
}

export struct Segment64 {
	fromX: float64;
	fromY: float64;
	toX: float64;
	toY: float64;
}

export function segment64(from: Vec2, to: Vec2): Segment64 {
	return {
		fromX: from.x as float64, fromY: from.y as float64,
		toX: to.x as float64, toY: to.y as float64,
	};
}

export struct IntersectionT {
	found: boolean;
	ta: float64;
	tb: float64;
}

export const NO_INTERSECTION: IntersectionT = { found: false, ta: 0.0, tb: 0.0 };

export function intersectionT(a: Segment64, b: Segment64): IntersectionT {
	if (
		(a.toX == b.toX && a.toY == b.toY) || (a.fromX == b.fromX && a.fromY == b.fromY) ||
		(a.fromX == b.toX && a.fromY == b.toY) || (a.toX == b.fromX && a.toY == b.fromY)
	) {
		return NO_INTERSECTION;
	}
	const v1x: float64 = a.toX - a.fromX;
	const v1y: float64 = a.toY - a.fromY;
	const v2x: float64 = b.toX - b.fromX;
	const v2y: float64 = b.toY - b.fromY;
	const cross: float64 = v1x * v2y - v1y * v2x;
	if (cross == 0.0) { return NO_INTERSECTION; }
	const sign: float64 = cross > 0.0 ? 1.0 : -1.0;
	const size: float64 = cross * sign;
	const v3x: float64 = b.fromX - a.fromX;
	const v3y: float64 = b.fromY - a.fromY;
	const t: float64 = (v3x * v2y - v3y * v2x) * sign;
	const u: float64 = (v3x * v1y - v3y * v1x) * sign;
	if (t < 0.0 || t > size || u < 0.0 || u > size) { return NO_INTERSECTION; }
	return { found: true, ta: t / size, tb: u / size };
}

export function sample32(s: Segment64, t: float64): Vec2 {
	const keep: float64 = 1.0 - t;
	return vec2(
		(keep * s.fromX + t * s.toX) as float32,
		(keep * s.fromY + t * s.toY) as float32,
	);
}
