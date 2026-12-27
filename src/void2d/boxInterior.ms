import { Bounds2D } from "./types";
import { sqrtf } from "../math/mat4";
import { fmax, fmin } from "./fillTessellator/geometry";

// Chromium splits a quad only when it saves this many fragments (renderer_settings.h:45 @6b40ebe7b0f6).
export const LEAST_SAVED_PIXELS: float32 = 128.0 * 128.0;
// The coverage ramp reaches one pixel past an edge.
export const RAMP: float32 = 1.0;

function arcInset(radius: float32, width: float32, along: float32): float32 {
	return fmax(width, radius - (radius - width) * along);
}

// GPUI's largest_border_interior (window.rs:5245 @a923622): the part of a box no border, corner or
// ramp reaches, on whole pixels, or null where it is too small to pay for leaving out. All in
// device pixels, `radii` as TL TR BR BL and `borders` as L T R B.
export function boxInterior(
	box: Bounds2D, radii: [float32, float32, float32, float32],
	borders: [float32, float32, float32, float32],
): Bounds2D | null {
	const w: float32 = box.xMax - box.xMin;
	const h: float32 = box.yMax - box.yMin;
	if (!(w * h >= LEAST_SAVED_PIXELS)) { return null; }
	const diagonal: float32 = sqrtf(w * w + h * h);
	const across: float32 = h / diagonal;
	const down: float32 = w / diagonal;
	const [tl, tr, br, bl] = radii;
	const [left, top, right, bottom] = borders;
	const x0: float32 = fmax(arcInset(tl, left, across), arcInset(bl, left, across));
	const y0: float32 = fmax(arcInset(tl, top, down), arcInset(tr, top, down));
	const x1: float32 = fmax(arcInset(tr, right, across), arcInset(br, right, across));
	const y1: float32 = fmax(arcInset(bl, bottom, down), arcInset(br, bottom, down));
	const inside: Bounds2D = {
		xMin: Math.ceil((box.xMin + x0 + RAMP) as float64) as float32,
		yMin: Math.ceil((box.yMin + y0 + RAMP) as float64) as float32,
		xMax: Math.floor((box.xMax - x1 - RAMP) as float64) as float32,
		yMax: Math.floor((box.yMax - y1 - RAMP) as float64) as float32,
	};
	const iw: float32 = inside.xMax - inside.xMin;
	const ih: float32 = inside.yMax - inside.yMin;
	return iw > 0.0 && ih > 0.0 && iw * ih >= LEAST_SAVED_PIXELS ? inside : null;
}

// The box around its interior as four strips: the whole width above and below, then the two sides.
export function stripsAround(box: Bounds2D, inside: Bounds2D): Bounds2D[4] {
	const reach: Bounds2D = {
		xMin: box.xMin - 2.0 * RAMP, yMin: box.yMin - 2.0 * RAMP,
		xMax: box.xMax + 2.0 * RAMP, yMax: box.yMax + 2.0 * RAMP,
	};
	return [
		{ ...reach, yMax: inside.yMin },
		{ ...reach, yMin: inside.yMax },
		{ xMin: reach.xMin, yMin: inside.yMin, xMax: inside.xMin, yMax: inside.yMax },
		{ xMin: inside.xMax, yMin: inside.yMin, xMax: reach.xMax, yMax: inside.yMax },
	];
}

export function overlap(a: Bounds2D, b: Bounds2D): Bounds2D {
	return {
		xMin: fmax(a.xMin, b.xMin), yMin: fmax(a.yMin, b.yMin),
		xMax: fmin(a.xMax, b.xMax), yMax: fmin(a.yMax, b.yMax),
	};
}
