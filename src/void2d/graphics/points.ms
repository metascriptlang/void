import { Vec2, vec2 } from "../types";
import { sinf, cosf } from "../../math/mat4";
import { cubicAt, quadAt } from "../stroke/curve";

export const TAU: float32 = 6.2831853;
const CIRCLE_TOLERANCE: float64 = 0.1;
const QUADRANT_MAX_SEG: int32 = 2275;

export function fanTris(count: int32): int32[] {
	const out: int32[] = [];
	for (let i: int32 = 1; i + 1 < count; i++) {
		out.push(0);
		out.push(i);
		out.push(i + 1);
	}
	return out;
}

// Impeller's ComputeQuadrantDivisions (tessellator.cc:84-154 @6c7c938f): no chord is further than a tenth
// of a pixel from its arc, for a shape drawn at the author's scale.
function quadrantSegs(r: float32): int32 {
	if (!(r > 0.0)) { return 1; }
	const n: float64 = Math.ceil(Math.PI * 0.25 / Math.acos(1.0 - CIRCLE_TOLERANCE / Math.ceil(r)));
	return n < (QUADRANT_MAX_SEG as float64) ? n as int32 : QUADRANT_MAX_SEG;
}

export function circleSegs(r: float32): int32 { return 4 * quadrantSegs(r); }

export function arcSegs(r: float32, sweep: float32): int32 {
	const turn: float64 = Math.abs(sweep) / TAU;
	return Math.max(Math.ceil((circleSegs(r) as float64) * turn), 1.0) as int32;
}

export function cornerArc(
	pts: Vec2[],
	ccx: float32,
	ccy: float32,
	r: float32,
	a0: float32,
	seg: int32,
): void {
	for (let i: int32 = 0; i <= seg; i++) {
		const a: float32 = a0 + TAU * 0.25 * ((i as float32) / (seg as float32));
		pts.push(vec2(ccx + cosf(a) * r, ccy + sinf(a) * r));
	}
}

export function ellipsePoints(
	cx: float32, cy: float32, rx: float32, ry: float32, seg: int32,
): Vec2[] {
	const pts: Vec2[] = [];
	const step: float32 = TAU / (seg as float32);
	for (let i: int32 = 0; i < seg; i++) {
		const a: float32 = step * (i as float32);
		pts.push(vec2(cx + cosf(a) * rx, cy + sinf(a) * ry));
	}
	return pts;
}

export function rectPoints(x: float32, y: float32, w: float32, h: float32): Vec2[] {
	return [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
}

export const RECT_TRIS: int32[] = [0, 1, 2, 0, 2, 3];

export function isFullTurn(angleLength: float32): boolean {
	return angleLength >= TAU || angleLength <= -TAU;
}

// h2d.Graphics.curveTo — quadratic Bézier flattened to points (compose with stroke/fill).
export function quadBezier(a: Vec2, ctrl: Vec2, b: Vec2, segments: int32): Vec2[] {
	let seg: int32 = segments;
	if (seg < 1) { seg = 1; }
	const pts: Vec2[] = [];
	for (let i: int32 = 0; i <= seg; i++) {
		pts.push(quadAt(a, ctrl, b, (i as float32) / (seg as float32)));
	}
	return pts;
}

// h2d.Graphics.cubicCurveTo — cubic Bézier flattened to points.
export function cubicBezier(a: Vec2, c1: Vec2, c2: Vec2, b: Vec2, segments: int32): Vec2[] {
	let seg: int32 = segments;
	if (seg < 1) { seg = 1; }
	const pts: Vec2[] = [];
	for (let i: int32 = 0; i <= seg; i++) {
		pts.push(cubicAt(a, c1, c2, b, (i as float32) / (seg as float32)));
	}
	return pts;
}
