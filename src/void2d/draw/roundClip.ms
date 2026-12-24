import { RoundClip, NO_ROUND_CLIP } from "../displayList";
import { Vec2 } from "../types";
import { CornerRadii } from "../boxStyle";
import { roundedRectDistance } from "../sdf";
import { maxFour } from "./extent";

@inline export function absf(v: float32): float32 { return v < 0.0 ? -v : v; }

// A point's fraction along each edge is its cross product with the other edge over the
// determinant, which stays exact under shear, where projecting on a normalised axis does not.
export function roundClipOf(
	tl: Vec2, tr: Vec2, bl: Vec2, w: float32, h: float32, radii: CornerRadii,
): RoundClip {
	const ex: float32 = tr.x - tl.x;
	const ey: float32 = tr.y - tl.y;
	const fx: float32 = bl.x - tl.x;
	const fy: float32 = bl.y - tl.y;
	const det: float32 = ex * fy - ey * fx;
	if (det == 0.0 || w <= 0.0 || h <= 0.0) { return NO_ROUND_CLIP; }
	const scale: float32 = Math.sqrt(
		(Math.sqrt((ex * ex + ey * ey) as float64) / (w as float64))
		* (Math.sqrt((fx * fx + fy * fy) as float64) / (h as float64))) as float32;
	const su: float32 = w * scale / det;
	const sv: float32 = h * scale / det;
	return {
		ux: fy * su, uy: -fx * su, uOffset: (tl.x * fy - tl.y * fx) * su + 0.5 * w * scale,
		uHalf: 0.5 * w * scale,
		vx: -ey * sv, vy: ex * sv, vOffset: (tl.y * ex - tl.x * ey) * sv + 0.5 * h * scale,
		vHalf: 0.5 * h * scale,
		topLeft: radii.topLeft * scale, topRight: radii.topRight * scale,
		bottomRight: radii.bottomRight * scale, bottomLeft: radii.bottomLeft * scale,
	};
}

@inline export function rounded(r: RoundClip): boolean {
	return r.topLeft > 0.0 || r.topRight > 0.0 || r.bottomRight > 0.0 || r.bottomLeft > 0.0;
}

const ROUND_TOLERANCE: float32 = 0.001;

function roundDistance(r: RoundClip, p: Vec2): float32 {
	return roundedRectDistance(
		p.x * r.ux + p.y * r.uy - r.uOffset, p.x * r.vx + p.y * r.vy - r.vOffset, r.uHalf, r.vHalf,
		maxFour(r.topLeft, r.topRight, r.bottomRight, r.bottomLeft));
}

function sameRoundFrame(a: RoundClip, b: RoundClip): boolean {
	return absf(a.ux - b.ux) < 0.0001 && absf(a.uy - b.uy) < 0.0001
		&& absf(a.vx - b.vx) < 0.0001 && absf(a.vy - b.vy) < 0.0001;
}

function cornerDiskInside(
	inner: RoundClip, sx: float32, sy: float32, radius: float32, outer: RoundClip,
): boolean {
	const limit: float32 = inner.uHalf < inner.vHalf ? inner.uHalf : inner.vHalf;
	const r: float32 = radius < limit ? radius : limit;
	const px: float32 = sx * (inner.uHalf - r) + inner.uOffset - outer.uOffset;
	const py: float32 = sy * (inner.vHalf - r) + inner.vOffset - outer.vOffset;
	return roundedRectDistance(px, py, outer.uHalf, outer.vHalf,
		maxFour(outer.topLeft, outer.topRight, outer.bottomRight, outer.bottomLeft)) + r
		<= ROUND_TOLERANCE;
}

// A rounded rect is the hull of its four corner disks, so it lies inside a convex shape when
// each disk does; `outer` is judged with its largest radius, which can only shrink it.
export function roundInside(inner: RoundClip, outer: RoundClip): boolean {
	return sameRoundFrame(inner, outer)
		&& cornerDiskInside(inner, -1.0, -1.0, inner.topLeft, outer)
		&& cornerDiskInside(inner, 1.0, -1.0, inner.topRight, outer)
		&& cornerDiskInside(inner, 1.0, 1.0, inner.bottomRight, outer)
		&& cornerDiskInside(inner, -1.0, 1.0, inner.bottomLeft, outer);
}

export function quadInside(tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2, outer: RoundClip): boolean {
	return roundDistance(outer, tl) <= ROUND_TOLERANCE
		&& roundDistance(outer, tr) <= ROUND_TOLERANCE
		&& roundDistance(outer, br) <= ROUND_TOLERANCE
		&& roundDistance(outer, bl) <= ROUND_TOLERANCE;
}
