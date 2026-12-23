import { Vec2, vec2 } from "../types";

// Wang's bound on the segments that keep a curve within `tolerance` of its chords
// (lyon_geom 2b484f04, quadratic_bezier.rs and cubic_bezier.rs flattened_segments_wang).
@inline export function wangSegments(l: float32, tolerance: float32): int32 {
	const err4: float32 = l / (64.0 * tolerance * tolerance);
	const n: float32 = Math.ceil(Math.sqrt(Math.sqrt(err4))) as float32;
	return n < 1.0 ? 1 : n as int32;
}

@inline export function quadSegments(p0: Vec2, p1: Vec2, p2: Vec2, tolerance: float32): int32 {
	const lx: float32 = (p0.x - 2.0 * p1.x + p2.x) * 2.0;
	const ly: float32 = (p0.y - 2.0 * p1.y + p2.y) * 2.0;
	return wangSegments(lx * lx + ly * ly, tolerance);
}

@inline export function cubicSegments(
	p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, tolerance: float32,
): int32 {
	const v1x: float32 = (p0.x - 2.0 * p1.x + p2.x) * 6.0;
	const v1y: float32 = (p0.y - 2.0 * p1.y + p2.y) * 6.0;
	const v2x: float32 = (p1.x - 2.0 * p2.x + p3.x) * 6.0;
	const v2y: float32 = (p1.y - 2.0 * p2.y + p3.y) * 6.0;
	return wangSegments(
		Math.max(v1x * v1x + v1y * v1y, v2x * v2x + v2y * v2y) as float32, tolerance,
	);
}

@inline export function quadAt(p0: Vec2, p1: Vec2, p2: Vec2, t: float32): Vec2 {
	const u: float32 = 1.0 - t;
	return vec2(
		u * u * p0.x + 2.0 * u * t * p1.x + t * t * p2.x,
		u * u * p0.y + 2.0 * u * t * p1.y + t * t * p2.y,
	);
}

@inline export function cubicAt(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, t: float32): Vec2 {
	const u: float32 = 1.0 - t;
	return vec2(
		u * u * u * p0.x + 3.0 * u * u * t * p1.x + 3.0 * u * t * t * p2.x + t * t * t * p3.x,
		u * u * u * p0.y + 3.0 * u * u * t * p1.y + 3.0 * u * t * t * p2.y + t * t * t * p3.y,
	);
}
