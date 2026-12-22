// The Trails module's formulas on one point, one vertex and one segment, in the shader vocabulary:
// T0 (trailRing.ms, trail.ms, void3d/particleWriter.ms writeTrails) and the GPU target's kernels
// (gpuTrails.ms) call the same source, as simBlocks.ms is shared for the particles themselves.

import { Vec3f, Vec4f, atan2, dot, sqrt, vec4f } from "../shader/std";

// The draws a trail reads: whether the ratio gives the particle one, how long its points live, and
// where between two curves or gradients its width and colour lie.
export const DRAW_TRAIL: uint32 = 34;
export const DRAW_TRAIL_LIFETIME: uint32 = 35;
export const DRAW_TRAIL_LOOK: uint32 = 36;

// A point's floats: its position, the particle's age when it was recorded and the distance the
// particle had travelled to it.
export const TRAIL_POINT_FLOATS: int32 = 5;

// How long a particle's points live: `share` of its lifetime, times its size when `bySize` is 1.
export function pointSeconds(share: float32, lifetime: float32, size: float32, bySize: float32): float32 {
	const seconds: float32 = share * lifetime;
	return bySize == 1.0 ? seconds * size : seconds;
}

export function pointExpired(age: float32, recorded: float32, seconds: float32): boolean {
	return age - recorded > seconds;
}

// The distance travelled to a new point `step` from the newest, which lies at `before`, or -1 when
// it is nearer than `minDistance` and is not recorded.
export function pointTravel(before: float32, step: float32, minDistance: float32): float32 {
	if (step < minDistance) { return -1.0; }
	return before + step;
}

// Where along a trail `total` long a vertex `s` from its newest one lies, from 0 to 1.
export function trailShare(s: float32, total: float32): float32 {
	return total > 0.0 ? s / total : 0.0;
}

// The texture coordinate of vertex `k` of `n`, newest first, by TrailTextureMode's number: Stretch,
// Tile, DistributePerSegment, RepeatPerSegment, Static. `travelled` is the distance from the trail's
// birth to its newest vertex.
export function trailU(
	mode: float32, scale: float32, share: float32, s: float32, k: float32, n: float32, travelled: float32,
): float32 {
	if (mode == 0.0) { return share; }
	if (mode == 1.0) { return s * scale; }
	if (mode == 2.0) { return n > 1.0 ? k / (n - 1.0) : 0.0; }
	if (mode == 3.0) { return k; }
	return (travelled - s) * scale;
}

export function trailWidth(width: float32, size: float32, bySize: float32): float32 {
	return bySize == 1.0 ? width * size : width;
}

export struct TrailEnd {
	place: Vec3f;
	width: float32;
	color: Vec4f;
	u: float32;
}

// The part of a Program.ParticleVisual instance a segment sets; its other floats are 0.
export struct TrailQuad {
	middle: Vec3f;
	length: float32;
	width: float32;
	// The program turns the quad's x axis clockwise by this, onto the segment.
	turn: float32;
	uv: Vec4f;
	color: Vec4f;
}

// The quad from `a` to `b` seen through a camera whose view plane is spanned by `right` and `up`: as
// long as the segment's projection on that plane, u along it and v across it on `tile`.
export function trailQuad(a: TrailEnd, b: TrailEnd, right: Vec3f, up: Vec3f, tile: Vec4f): TrailQuad {
	const d: Vec3f = b.place - a.place;
	const across: float32 = dot(d, right);
	const along: float32 = dot(d, up);
	const square: float32 = across * across + along * along;
	return {
		middle: (a.place + b.place) * 0.5,
		length: square > 0.0 ? sqrt(square) : 0.0,
		width: (a.width + b.width) * 0.5,
		turn: across == 0.0 && along == 0.0 ? 0.0 : atan2(-along, across),
		uv: vec4f(tile.x + (tile.z - tile.x) * a.u, tile.y, tile.x + (tile.z - tile.x) * b.u, tile.w),
		color: (a.color + b.color) * 0.5,
	};
}
