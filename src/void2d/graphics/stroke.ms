import { NodeRef, GraphicsMesh } from "../node";
import { Vec2, Color, vec2 } from "../types";
import { FRINGE_HALF_WIDTH } from "../draw";
import { sqrtf } from "../../math/mat4";
import { meshOf, NO_UV, NO_NORMAL, Corner, tri, edgeVtx, fringeQuad } from "./mesh";
import { DEGENERATE_LEN, segNormal } from "./contour";
import { rectPoints } from "./points";

const MITER_LIMIT: float32 = 4.0;

function halfLength(a: Vec2, b: Vec2): float32 {
	const dx: float32 = b.x - a.x;
	const dy: float32 = b.y - a.y;
	return sqrtf(dx * dx + dy * dy) * 0.5;
}

export function strokeLine(
	this g: NodeRef,
	a: Vec2,
	b: Vec2,
	width: float32,
	color: Color,
): NodeRef {
	meshOf(g, "strokeLine");
	const dx: float32 = b.x - a.x;
	const dy: float32 = b.y - a.y;
	if (sqrtf(dx * dx + dy * dy) < DEGENERATE_LEN) { return g; }
	return g.strokePoly([a, b], width, color, false);
}

function negated(v: Vec2): Vec2 { return vec2(-v.x, -v.y); }

// The outer corners of each vertex: butt at open ends, miter (clamped) at joints.
function strokeCorners(
	pts: Vec2[], hw: float32, closed: boolean, left: Corner[], right: Corner[],
): void {
	const m: int32 = pts.length as int32;
	for (let i: int32 = 0; i < m; i++) {
		const hasPrev: boolean = closed || i > 0;
		const hasNext: boolean = closed || i < m - 1;
		const pi: int32 = (i - 1 + m) % m;
		const ni: int32 = (i + 1) % m;
		const n1 = hasPrev ? segNormal(pts[pi].x, pts[pi].y, pts[i].x, pts[i].y) : NO_NORMAL;
		const n2 = hasNext ? segNormal(pts[i].x, pts[i].y, pts[ni].x, pts[ni].y) : NO_NORMAL;
		let nx: float32 = 0.0;
		let ny: float32 = 0.0;
		let leftBefore: Vec2 = n1;
		let leftAfter: Vec2 = n2;
		let rightBefore: Vec2 = negated(n1);
		let rightAfter: Vec2 = negated(n2);
		let limitBefore: float32 = hw;
		let limitAfter: float32 = hw;
		if (hasPrev && hasNext) {
			let mxn: float32 = n1.x + n2.x;
			let myn: float32 = n1.y + n2.y;
			const ml: float32 = sqrtf(mxn * mxn + myn * myn);
			if (ml < DEGENERATE_LEN) { mxn = n1.x; myn = n1.y; }
			else { mxn = mxn / ml; myn = myn / ml; }
			const d: float32 = mxn * n1.x + myn * n1.y;
			let scale: float32 = d > 0.1 ? 1.0 / d : MITER_LIMIT;
			if (scale > MITER_LIMIT) { scale = MITER_LIMIT; }
			nx = mxn * hw * scale;
			ny = myn * hw * scale;
		} else if (hasNext) {
			nx = n2.x * hw;
			ny = n2.y * hw;
			const cap: Vec2 = vec2(-n2.y, n2.x);
			leftBefore = cap;
			rightBefore = cap;
			limitBefore = halfLength(pts[i], pts[ni]);
		} else {
			nx = n1.x * hw;
			ny = n1.y * hw;
			const cap: Vec2 = vec2(n1.y, -n1.x);
			leftAfter = cap;
			rightAfter = cap;
			limitAfter = halfLength(pts[pi], pts[i]);
		}
		left.push({
			p: vec2(pts[i].x + nx, pts[i].y + ny), before: leftBefore, after: leftAfter,
			limitBefore: limitBefore, limitAfter: limitAfter,
		});
		right.push({
			p: vec2(pts[i].x - nx, pts[i].y - ny), before: rightBefore, after: rightAfter,
			limitBefore: limitBefore, limitAfter: limitAfter,
		});
	}
}

export function strokePoly(
	this g: NodeRef,
	pts: Vec2[],
	width: float32,
	color: Color,
	closed: boolean,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "strokePoly");
	const m: int32 = pts.length as int32;
	if (m < 2) { return g; }
	const left: Corner[] = [];
	const right: Corner[] = [];
	strokeCorners(pts, width * 0.5, closed, left, right);
	const segs: int32 = closed ? m : (m - 1);
	if (!target.antialias) {
		for (let s: int32 = 0; s < segs; s++) {
			const a: int32 = s;
			const b: int32 = (s + 1) % m;
			tri(target, left[a].p, right[a].p, right[b].p, color);
			tri(target, left[a].p, right[b].p, left[b].p, color);
		}
		return g;
	}
	for (let s: int32 = 0; s < segs; s++) {
		const a: int32 = s;
		const b: int32 = (s + 1) % m;
		edgeVtx(target, true, left[a], NO_UV, color, -FRINGE_HALF_WIDTH);
		edgeVtx(target, true, right[a], NO_UV, color, -FRINGE_HALF_WIDTH);
		edgeVtx(target, true, right[b], NO_UV, color, -FRINGE_HALF_WIDTH);
		edgeVtx(target, true, left[a], NO_UV, color, -FRINGE_HALF_WIDTH);
		edgeVtx(target, true, right[b], NO_UV, color, -FRINGE_HALF_WIDTH);
		edgeVtx(target, true, left[b], NO_UV, color, -FRINGE_HALF_WIDTH);
	}
	for (let s: int32 = 0; s < segs; s++) {
		const a: int32 = s;
		const b: int32 = (s + 1) % m;
		fringeQuad(target, true, left[a], left[b], NO_UV, color);
		fringeQuad(target, true, right[b], right[a], NO_UV, color);
	}
	if (!closed) {
		fringeQuad(target, true, right[0], left[0], NO_UV, color);
		fringeQuad(target, true, left[m - 1], right[m - 1], NO_UV, color);
	}
	return g;
}

export function strokeRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	width: float32,
	color: Color,
): NodeRef {
	return g.strokePoly(rectPoints(x, y, w, h), width, color, true);
}
