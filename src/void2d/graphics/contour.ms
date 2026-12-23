import { GraphicsMesh } from "../node";
import { Vec2, Color, vec2 } from "../types";
import { FRINGE_HALF_WIDTH } from "../draw";
import { sqrtf } from "../../math/mat4";
import { FillRule, FillTessellation, tessellateFill } from "../fillTessellator";
import { UvMap, NO_NORMAL, Corner, plainVtx, edgeVtx, fringeQuad } from "./mesh";
import { ResolvedFill, fillBoundary } from "./boundary";

export const DEGENERATE_LEN: float32 = 0.0001;

export enum EdgeLimit {
	Parallel,
	Convex,
	Ring,
}

const EXACT_EDGE_WIDTHS_UP_TO: int32 = 256;

function isNormal(v: Vec2): boolean { return v.x != 0.0 || v.y != 0.0; }

function loopStart(loopEnds: Readonly<Span<int32>>, k: int32): int32 {
	return k == 0 ? 0 : loopEnds[k - 1];
}

// The sign that turns a left normal of `loop` away from the region it bounds.
function outwardSign(loop: Readonly<Span<Vec2>>): float32 {
	let area: float32 = 0.0;
	const count: int32 = loop.length as int32;
	for (let i: int32 = 0; i < count; i++) {
		const j: int32 = i + 1 < count ? i + 1 : 0;
		area = area + loop[i].x * loop[j].y - loop[j].x * loop[i].y;
	}
	return area > 0.0 ? -1.0 : 1.0;
}

// Every point with the normals and limits of its nearest edges of any length, which a point no
// edge reaches has none of.
function cornersOf(
	pts: Readonly<Span<Vec2>>, loopEnds: Readonly<Span<int32>>, edgeNormals: Vec2[],
	edgeLimits: float32[],
): Corner[] {
	const corners: Corner[] = [];
	for (let k: int32 = 0; k < (loopEnds.length as int32); k++) {
		const start: int32 = loopStart(loopEnds, k);
		const end: int32 = loopEnds[k];
		const size: int32 = end - start;
		for (let i: int32 = start; i < end; i++) {
			let before: Vec2 = NO_NORMAL;
			let after: Vec2 = NO_NORMAL;
			let limitBefore: float32 = 0.0;
			let limitAfter: float32 = 0.0;
			for (let step: int32 = 1; step <= size; step++) {
				const edge: int32 = start + (i - start - step + size * 2) % size;
				if (isNormal(edgeNormals[edge])) {
					before = edgeNormals[edge];
					limitBefore = edgeLimits[edge];
					break;
				}
			}
			for (let step: int32 = 0; step < size; step++) {
				const edge: int32 = start + (i - start + step) % size;
				if (isNormal(edgeNormals[edge])) {
					after = edgeNormals[edge];
					limitAfter = edgeLimits[edge];
					break;
				}
			}
			corners.push({
				p: pts[i], before: before, after: after, limitBefore: limitBefore,
				limitAfter: limitAfter,
			});
		}
	}
	for (let i: int32 = loopEnds[(loopEnds.length as int32) - 1]; i < (pts.length as int32); i++) {
		corners.push({
			p: pts[i], before: NO_NORMAL, after: NO_NORMAL, limitBefore: 0.0, limitAfter: 0.0,
		});
	}
	return corners;
}

// A filled region bounded by `pts`: loop k ends before `loopEnds[k]`, a hole is wound against
// loop 0, and `tris` index `pts`. With antialias the body is drawn half a device pixel inside
// every edge and a fringe ramps coverage to zero half a pixel outside it.
export function contourFill(
	n: GraphicsMesh,
	counted: boolean,
	pts: Readonly<Span<Vec2>>,
	loopEnds: Readonly<Span<int32>>,
	tris: Readonly<Span<int32>>,
	map: UvMap,
	color: Color,
	rule: EdgeLimit,
): void {
	if ((loopEnds.length as int32) == 0) { return; }
	const total: int32 = loopEnds[(loopEnds.length as int32) - 1];
	if (total < 3) { return; }
	if (!n.antialias) {
		for (const k of tris) { plainVtx(n, counted, pts[k], map, color); }
		return;
	}
	const outward: float32 = outwardSign(pts[0..loopEnds[0]]);
	const edgeNormals: Vec2[] = [];
	const nextOf: int32[] = [];
	for (let k: int32 = 0; k < (loopEnds.length as int32); k++) {
		const start: int32 = loopStart(loopEnds, k);
		const end: int32 = loopEnds[k];
		for (let i: int32 = start; i < end; i++) {
			const j: int32 = i + 1 < end ? i + 1 : start;
			const left: Vec2 = segNormal(pts[i].x, pts[i].y, pts[j].x, pts[j].y);
			edgeNormals.push(vec2(left.x * outward, left.y * outward));
			nextOf.push(j);
		}
	}
	const edgeLimits: float32[] = edgeHalfWidths(pts, loopEnds, edgeNormals, rule);
	const corners: Corner[] = cornersOf(pts, loopEnds, edgeNormals, edgeLimits);
	for (const k of tris) {
		edgeVtx(n, counted, corners[k], map, color, -FRINGE_HALF_WIDTH);
	}
	for (let i: int32 = 0; i < total; i++) {
		if (isNormal(edgeNormals[i])) {
			fringeQuad(n, counted, corners[i], corners[nextOf[i]], map, color);
		}
	}
}

function areaOverPerimeter(pts: Readonly<Span<Vec2>>, loopEnds: Readonly<Span<int32>>): float32 {
	let area: float32 = 0.0;
	let perimeter: float32 = 0.0;
	for (let k: int32 = 0; k < (loopEnds.length as int32); k++) {
		const start: int32 = loopStart(loopEnds, k);
		const end: int32 = loopEnds[k];
		let loopArea: float32 = 0.0;
		for (let i: int32 = start; i < end; i++) {
			const j: int32 = i + 1 < end ? i + 1 : start;
			loopArea = loopArea + pts[i].x * pts[j].y - pts[j].x * pts[i].y;
			const dx: float32 = pts[j].x - pts[i].x;
			const dy: float32 = pts[j].y - pts[i].y;
			perimeter = perimeter + sqrtf(dx * dx + dy * dy);
		}
		area = area + loopArea * 0.5;
	}
	const unsigned: float32 = area < 0.0 ? -area : area;
	return perimeter > 0.0 ? unsigned / perimeter : 0.0;
}

// Each edge's inset limit, in local units along that edge's normal, so a non-uniform scale
// collapses the axis it compresses. Parallel: half the outline's inward extent, exact where
// each edge faces a parallel one (rects). Convex: that extent capped by 2A/P, the inradius of
// a triangle or a regular polygon, past which their insets cross. Ring, a contour with holes,
// or a loop longer than EXACT_EDGE_WIDTHS_UP_TO: area over perimeter, exact for a ring and the
// convex lower bound otherwise.
function edgeHalfWidths(
	pts: Readonly<Span<Vec2>>,
	loopEnds: Readonly<Span<int32>>,
	normals: Readonly<Span<Vec2>>,
	rule: EdgeLimit,
): float32[] {
	const out: float32[] = [];
	const total: int32 = loopEnds[(loopEnds.length as int32) - 1];
	const uniform: float32 = areaOverPerimeter(pts, loopEnds);
	const exact: boolean = rule != EdgeLimit.Ring && (loopEnds.length as int32) == 1
		&& total <= EXACT_EDGE_WIDTHS_UP_TO;
	if (!exact) {
		for (let i: int32 = 0; i < total; i++) { out.push(uniform); }
		return out;
	}
	const cap: float32 = rule == EdgeLimit.Convex ? 2.0 * uniform : -1.0;
	for (let i: int32 = 0; i < total; i++) {
		let deepest: float32 = 0.0;
		for (let v: int32 = 0; v < total; v++) {
			const inward: float32 = (pts[i].x - pts[v].x) * normals[i].x
				+ (pts[i].y - pts[v].y) * normals[i].y;
			if (inward > deepest) { deepest = inward; }
		}
		const half: float32 = deepest * 0.5;
		out.push(cap >= 0.0 && cap < half ? cap : half);
	}
	return out;
}

// left-hand unit normal of segment a→b (zero vector if degenerate).
export function segNormal(ax: float32, ay: float32, bx: float32, by: float32): Vec2 {
	const dx: float32 = bx - ax;
	const dy: float32 = by - ay;
	const len: float32 = sqrtf(dx * dx + dy * dy);
	if (len < DEGENERATE_LEN) { return vec2(0.0, 0.0); }
	return vec2(-dy / len, dx / len);
}

export function outlineFill(
	n: GraphicsMesh,
	counted: boolean,
	pts: Readonly<Span<Vec2>>,
	loopEnds: Readonly<Span<int32>>,
	rule: FillRule,
	map: UvMap,
	color: Color,
): void {
	if ((loopEnds.length as int32) == 0 || loopEnds[(loopEnds.length as int32) - 1] < 3) { return; }
	const fill: FillTessellation = tessellateFill(pts, loopEnds, rule);
	if (!n.antialias) {
		for (const v of fill.triangles) { plainVtx(n, counted, fill.positions[v], map, color); }
		return;
	}
	const resolved: ResolvedFill = fillBoundary(fill);
	const limit: EdgeLimit = (resolved.loopEnds.length as int32) == 1 ? EdgeLimit.Convex : EdgeLimit.Ring;
	contourFill(n, counted, resolved.points, resolved.loopEnds, resolved.tris, map, color, limit);
}
