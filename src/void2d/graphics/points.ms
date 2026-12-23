import { Vec2, vec2 } from "../types";
import { sinf, cosf } from "../../math/mat4";

export const TAU: float32 = 6.2831853;
const CIRCLE_MAX_SEG: int32 = 64;

export function fanTris(count: int32): int32[] {
	const out: int32[] = [];
	for (let i: int32 = 1; i + 1 < count; i++) {
		out.push(0);
		out.push(i);
		out.push(i + 1);
	}
	return out;
}

export function arcSegs(r: float32, sweep: float32): int32 {
	const s: float32 = sweep < 0.0 ? -sweep : sweep;
	let n: int32 = ((r * s * 0.3) as int32) + 3;
	if (n > CIRCLE_MAX_SEG) { n = CIRCLE_MAX_SEG; }
	return n;
}

export function circleSegs(r: float32): int32 {
	const seg: int32 = (r as int32) / 2 + 8;
	return seg > CIRCLE_MAX_SEG ? CIRCLE_MAX_SEG : seg;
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

export function ellipsePoints(cx: float32, cy: float32, rx: float32, ry: float32, seg: int32): Vec2[] {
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
		const t: float32 = (i as float32) / (seg as float32);
		const u: float32 = 1.0 - t;
		const x: float32 = u * u * a.x + 2.0 * u * t * ctrl.x + t * t * b.x;
		const y: float32 = u * u * a.y + 2.0 * u * t * ctrl.y + t * t * b.y;
		pts.push(vec2(x, y));
	}
	return pts;
}

// h2d.Graphics.cubicCurveTo — cubic Bézier flattened to points.
export function cubicBezier(a: Vec2, c1: Vec2, c2: Vec2, b: Vec2, segments: int32): Vec2[] {
	let seg: int32 = segments;
	if (seg < 1) { seg = 1; }
	const pts: Vec2[] = [];
	for (let i: int32 = 0; i <= seg; i++) {
		const t: float32 = (i as float32) / (seg as float32);
		const u: float32 = 1.0 - t;
		const x: float32 = u * u * u * a.x + 3.0 * u * u * t * c1.x + 3.0 * u * t * t * c2.x +
			t * t * t * b.x;
		const y: float32 = u * u * u * a.y + 3.0 * u * u * t * c1.y + 3.0 * u * t * t * c2.y +
			t * t * t * b.y;
		pts.push(vec2(x, y));
	}
	return pts;
}
