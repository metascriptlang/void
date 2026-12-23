import { Vec2f, Vec4f, abs, clamp, length, max, min, vec2f } from "../../shader/std";

// Negative inside. `r` is clamped to the largest radius the box can hold, because a radius past
// that is not a rounded rect at all and silently produces a lens shape. src/void2d/sdf.ms holds
// the same arithmetic, which tests/oracle/coverage.ms judges against supersampled geometry.
export function roundedRectDistance(p: Vec2f, half: Vec2f, r: float32): float32 {
	const rr = clamp(r, 0.0, min(half.x, half.y));
	const q = abs(p) - (half - rr);
	return length(max(q, vec2f(0.0))) + min(max(q.x, q.y), 0.0) - rr;
}

// One row of a selection, as Zed's HighlightedRange turns its corners (editor/src/element.rs:11384
// @424843ec): where the row above or below reaches as far the edge runs straight on, where it stops
// short this row's corner is round, and where it reaches further the inner corner is filled.
// `reach` is that row's x from this row's left edge and its width, 0 for none.
export function selectionDistance(
	p: Vec2f, half: Vec2f, radius: float32, reach: Vec2f,
): float32 {
	const width = half.x * 2.0;
	const end = reach.x + reach.y;
	const joined = reach.y > 0.0 && reach.x < width && end > 0.0;
	const beyond = joined ? (p.x < 0.0 ? -reach.x : end - width) : -2.0 * radius;
	const r = min(min(radius, min(half.x, half.y)), abs(beyond) * 0.5);
	const past = abs(p) - half;
	const q = vec2f(beyond > 0.0 ? r - past.x : r + past.x, r + past.y);
	const corner = length(max(q, vec2f(0.0))) + min(max(q.x, q.y), 0.0) - r;
	if (beyond > 0.0) {
		return max(-corner, past.x - r);
	}
	return joined ? min(corner, past.x - beyond) : corner;
}

export function cornerRadius(p: Vec2f, radii: Vec4f): float32 {
	return p.x < 0.0 ? (p.y < 0.0 ? radii.x : radii.w) : (p.y < 0.0 ? radii.y : radii.z);
}

// Linear, measured rather than inherited: a straight edge cuts a pixel's area linearly in its
// distance from the centre, where smoothstep overshoots by up to 0.094 (24 levels of 255);
// tests/oracle/coverage.ms convicted it and keeps the curve as a case that must fail.
export function coverageFromDistance(d: float32, aa: float32): float32 {
	if (aa <= 0.0) {
		return d <= 0.0 ? 1.0 : 0.0;
	}
	return clamp(0.5 - d / aa, 0.0, 1.0);
}

// The gradient-normalised distance to an ellipse centred on the origin, exact on the edge
// (iquilezles.org/articles/ellipsoids), which GPUI's quarter_ellipse_sdf leaves as a TODO.
export function ellipseDistance(p: Vec2f, radii: Vec2f): float32 {
	const k = length(p / radii);
	return k * (k - 1.0) / length(p / (radii * radii));
}
