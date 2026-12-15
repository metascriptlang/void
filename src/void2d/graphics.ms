// Void 2D Graphics — h2d.Graphics-style vector drawing as a retained local-space mesh.
// Each vertex is x/y, u/v and rgba; an operation list preserves fill order while selecting
// texture, gradient or pattern state for contiguous vertex ranges.
// fillPolygon fills any outline under a fill rule (lyon sweep); strokePoly uses miter joins with a
// bevel-style clamp at sharp angles (correct for any alpha — no overlapping geometry).

import { NodeRef, GraphicsMesh, DrawKind, Changed } from "./node";
import { Vec2, Color, Tile, vec2, rgba } from "./types";
import { GradientSpace } from "./gradient";
import { EDGE_FLOATS, FRINGE_HALF_WIDTH } from "./draw";
import { GRADIENT_RAMP_FLOATS } from "./displayList";
import { sinf, cosf, sqrtf } from "../math/mat4";
import {
	FillRule,
	FillTessellation,
	DEFAULT_FILL_RULE,
	tessellateFill,
} from "./fillTessellator";

const TAU: float32 = 6.2831853;
const CIRCLE_MAX_SEG: int32 = 64;
const DEGENERATE_LEN: float32 = 0.0001;
const MITER_LIMIT: float32 = 4.0;
const white: Color = rgba(1.0, 1.0, 1.0, 1.0);
const NO_NORMAL: Vec2 = vec2(0.0, 0.0);

export enum GraphicsOpKind {
	Mesh,
	LinearGradient,
	RadialGradient,
	SlashPattern,
	CheckerPattern,
	LinearRamp,
	FocalRadialRamp,
}

export const GRAPHICS_OP_FLOATS: int32 = 24;
export const GFX_OP_KIND: int32 = 0;
export const GFX_OP_VERTEX_OFFSET: int32 = 1;
export const GFX_OP_VERTEX_COUNT: int32 = 2;
export const GFX_OP_SPACE: int32 = 3;
export const GFX_OP_DITHER: int32 = 4;
export const GFX_OP_MIDDLE: int32 = 5;
export const GFX_OP_COLOR0: int32 = 8;
export const GFX_OP_COLOR1: int32 = 12;
export const GFX_OP_COLOR2: int32 = 16;
export const GFX_OP_PARAMS: int32 = 20;

export struct UvMap {
	ux: float32;
	uy: float32;
	uc: float32;
	vx: float32;
	vy: float32;
	vc: float32;
}

const NO_UV: UvMap = { ux: 0.0, uy: 0.0, uc: 0.0, vx: 0.0, vy: 0.0, vc: 0.0 };

struct Corner {
	p: Vec2;
	before: Vec2;
	after: Vec2;
	limitBefore: float32;
	limitAfter: float32;
}

enum EdgeLimit {
	Parallel,
	Convex,
	Ring,
}

const EXACT_EDGE_WIDTHS_UP_TO: int32 = 256;

function pushMeshVertex(
	n: GraphicsMesh,
	x: float32,
	y: float32,
	u: float32,
	v: float32,
	c: Color,
): void {
	n.mesh.push(x);
	n.mesh.push(y);
	n.mesh.push(u);
	n.mesh.push(v);
	n.mesh.push(c.r);
	n.mesh.push(c.g);
	n.mesh.push(c.b);
	n.mesh.push(c.a);
	n.stale = true;
}

function rawVtx(n: GraphicsMesh, x: float32, y: float32, u: float32, v: float32, c: Color): void {
	pushMeshVertex(n, x, y, u, v, c);
	for (let k: int32 = 0; k < EDGE_FLOATS; k++) { n.edges.push(0.0 as float32); }
}

function beginMeshVertex(n: GraphicsMesh): int32 {
	const total: int32 = n.records.length as int32;
	let base: int32 = total - GRAPHICS_OP_FLOATS;
	if (base < 0 || (n.records[base + GFX_OP_KIND] as int32) != (GraphicsOpKind.Mesh as int32)) {
		base = total;
		for (let i: int32 = 0; i < GRAPHICS_OP_FLOATS; i++) { n.records.push(0.0 as float32); }
		n.records[base + GFX_OP_KIND] = (GraphicsOpKind.Mesh as int32) as float32;
		n.records[base + GFX_OP_VERTEX_OFFSET] = ((n.mesh.length as int32) / 8) as float32;
	}
	n.records[base + GFX_OP_VERTEX_COUNT] = n.records[base + GFX_OP_VERTEX_COUNT] + 1.0;
	return base;
}

function vtx(n: GraphicsMesh, x: float32, y: float32, u: float32, v: float32, c: Color): void {
	beginMeshVertex(n);
	rawVtx(n, x, y, u, v, c);
}
function tri(n: GraphicsMesh, a: Vec2, b: Vec2, c: Vec2, color: Color): void {
	vtx(n, a.x, a.y, 0.0, 0.0, color);
	vtx(n, b.x, b.y, 0.0, 0.0, color);
	vtx(n, c.x, c.y, 0.0, 0.0, color);
}

function mapU(map: UvMap, p: Vec2): float32 { return map.ux * p.x + map.uy * p.y + map.uc; }
function mapV(map: UvMap, p: Vec2): float32 { return map.vx * p.x + map.vy * p.y + map.vc; }

function plainVtx(n: GraphicsMesh, counted: boolean, p: Vec2, map: UvMap, c: Color): void {
	if (counted) { beginMeshVertex(n); }
	rawVtx(n, p.x, p.y, mapU(map, p), mapV(map, p), c);
}

function edgeVtx(
	n: GraphicsMesh,
	counted: boolean,
	corner: Corner,
	map: UvMap,
	c: Color,
	shift: float32,
): void {
	if (counted) { beginMeshVertex(n); }
	pushMeshVertex(n, corner.p.x, corner.p.y, mapU(map, corner.p), mapV(map, corner.p), c);
	n.edges.push(corner.before.x);
	n.edges.push(corner.before.y);
	n.edges.push(corner.after.x);
	n.edges.push(corner.after.y);
	n.edges.push(shift);
	n.edges.push(corner.limitBefore);
	n.edges.push(corner.limitAfter);
	n.edges.push(map.ux);
	n.edges.push(map.uy);
	n.edges.push(map.vx);
	n.edges.push(map.vy);
	n.fringed = true;
}

function transparent(c: Color): Color { return rgba(c.r, c.g, c.b, 0.0); }

function fringeQuad(
	n: GraphicsMesh,
	counted: boolean,
	a: Corner,
	b: Corner,
	map: UvMap,
	color: Color,
): void {
	const clear: Color = transparent(color);
	edgeVtx(n, counted, a, map, color, -FRINGE_HALF_WIDTH);
	edgeVtx(n, counted, a, map, clear, FRINGE_HALF_WIDTH);
	edgeVtx(n, counted, b, map, color, -FRINGE_HALF_WIDTH);
	edgeVtx(n, counted, a, map, clear, FRINGE_HALF_WIDTH);
	edgeVtx(n, counted, b, map, clear, FRINGE_HALF_WIDTH);
	edgeVtx(n, counted, b, map, color, -FRINGE_HALF_WIDTH);
}

function halfLength(a: Vec2, b: Vec2): float32 {
	const dx: float32 = b.x - a.x;
	const dy: float32 = b.y - a.y;
	return sqrtf(dx * dx + dy * dy) * 0.5;
}

function isNormal(v: Vec2): boolean { return v.x != 0.0 || v.y != 0.0; }

function loopStart(loopEnds: Readonly<Span<int32>>, k: int32): int32 {
	return k == 0 ? 0 : loopEnds[k - 1];
}

// A filled region bounded by `pts`: loop k ends before `loopEnds[k]`, a hole is wound against
// loop 0, and `tris` index `pts`. With antialias the body is drawn half a device pixel inside
// every edge and a fringe ramps coverage to zero half a pixel outside it.
function contourFill(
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
	let area: float32 = 0.0;
	const firstEnd: int32 = loopEnds[0];
	for (let i: int32 = 0; i < firstEnd; i++) {
		const j: int32 = i + 1 < firstEnd ? i + 1 : 0;
		area = area + pts[i].x * pts[j].y - pts[j].x * pts[i].y;
	}
	const outward: float32 = area > 0.0 ? -1.0 : 1.0;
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
	for (let i: int32 = total; i < (pts.length as int32); i++) {
		corners.push({
			p: pts[i], before: NO_NORMAL, after: NO_NORMAL, limitBefore: 0.0, limitAfter: 0.0,
		});
	}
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

function fanTris(count: int32): int32[] {
	const out: int32[] = [];
	for (let i: int32 = 1; i + 1 < count; i++) {
		out.push(0);
		out.push(i);
		out.push(i + 1);
	}
	return out;
}

function arcSegs(r: float32, sweep: float32): int32 {
	const s: float32 = sweep < 0.0 ? -sweep : sweep;
	let n: int32 = ((r * s * 0.3) as int32) + 3;
	if (n > CIRCLE_MAX_SEG) { n = CIRCLE_MAX_SEG; }
	return n;
}

function circleSegs(r: float32): int32 {
	const seg: int32 = (r as int32) / 2 + 8;
	return seg > CIRCLE_MAX_SEG ? CIRCLE_MAX_SEG : seg;
}

function cornerArc(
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

function ellipsePoints(cx: float32, cy: float32, rx: float32, ry: float32, seg: int32): Vec2[] {
	const pts: Vec2[] = [];
	const step: float32 = TAU / (seg as float32);
	for (let i: int32 = 0; i < seg; i++) {
		const a: float32 = step * (i as float32);
		pts.push(vec2(cx + cosf(a) * rx, cy + sinf(a) * ry));
	}
	return pts;
}

// left-hand unit normal of segment a→b (zero vector if degenerate).
function segNormal(ax: float32, ay: float32, bx: float32, by: float32): Vec2 {
	const dx: float32 = bx - ax;
	const dy: float32 = by - ay;
	const len: float32 = sqrtf(dx * dx + dy * dy);
	if (len < DEGENERATE_LEN) { return vec2(0.0, 0.0); }
	return vec2(-dy / len, dx / len);
}

function meshOf(g: NodeRef, call: string): GraphicsMesh {
	const i: int32 = g.liveRow(call);
	const kind: DrawKind = g.scene.kinds[i];
	if (kind !== DrawKind.Graphics) {
		console.log(
			`void2d: ${call} asked of a ${kind.toString()} node; only a Graphics has a mesh`,
		);
		unreachable;
	}
	g.scene.markChanged(i, Changed.Content);
	return g.scene.meshes[g.scene.payloads[i]];
}

export function setAntialias(this g: NodeRef, on: boolean): NodeRef {
	const target: GraphicsMesh = meshOf(g, "setAntialias");
	target.antialias = on;
	return g;
}

export function fillTriangle(this g: NodeRef, a: Vec2, b: Vec2, c: Vec2, color: Color): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTriangle");
	contourFill(target, true, [a, b, c], [3], [0, 1, 2], NO_UV, color, EdgeLimit.Convex);
	return g;
}

function rectPoints(x: float32, y: float32, w: float32, h: float32): Vec2[] {
	return [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
}

const RECT_TRIS: int32[] = [0, 1, 2, 0, 2, 3];

export function fillRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillRect");
	contourFill(target, true, rectPoints(x, y, w, h), [4], RECT_TRIS, NO_UV, color,
		EdgeLimit.Parallel);
	return g;
}

export function fillConvex(this g: NodeRef, pts: Vec2[], color: Color): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillConvex");
	const m: int32 = pts.length as int32;
	contourFill(target, true, pts, [m], fanTris(m), NO_UV, color, EdgeLimit.Convex);
	return g;
}

function appendOp(
	n: GraphicsMesh,
	kind: GraphicsOpKind,
	vertexOffset: int32,
	vertexCount: int32,
	space: GradientSpace,
	dither: boolean,
	middle: float32,
	c0: Color,
	c1: Color,
	c2: Color,
	p0: float32,
	p1: float32,
	p2: float32,
	p3: float32,
): void {
	const base: int32 = n.records.length as int32;
	for (let i: int32 = 0; i < GRAPHICS_OP_FLOATS; i++) { n.records.push(0.0 as float32); }
	n.records[base + GFX_OP_KIND] = (kind as int32) as float32;
	n.records[base + GFX_OP_VERTEX_OFFSET] = vertexOffset as float32;
	n.records[base + GFX_OP_VERTEX_COUNT] = vertexCount as float32;
	n.records[base + GFX_OP_SPACE] = (space as int32) as float32;
	n.records[base + GFX_OP_DITHER] = dither ? 1.0 : 0.0;
	n.records[base + GFX_OP_MIDDLE] = middle;
	n.records[base + GFX_OP_COLOR0] = c0.r;
	n.records[base + GFX_OP_COLOR0 + 1] = c0.g;
	n.records[base + GFX_OP_COLOR0 + 2] = c0.b;
	n.records[base + GFX_OP_COLOR0 + 3] = c0.a;
	n.records[base + GFX_OP_COLOR1] = c1.r;
	n.records[base + GFX_OP_COLOR1 + 1] = c1.g;
	n.records[base + GFX_OP_COLOR1 + 2] = c1.b;
	n.records[base + GFX_OP_COLOR1 + 3] = c1.a;
	n.records[base + GFX_OP_COLOR2] = c2.r;
	n.records[base + GFX_OP_COLOR2 + 1] = c2.g;
	n.records[base + GFX_OP_COLOR2 + 2] = c2.b;
	n.records[base + GFX_OP_COLOR2 + 3] = c2.a;
	n.records[base + GFX_OP_PARAMS] = p0;
	n.records[base + GFX_OP_PARAMS + 1] = p1;
	n.records[base + GFX_OP_PARAMS + 2] = p2;
	n.records[base + GFX_OP_PARAMS + 3] = p3;
}

export struct ResolvedFill {
	points: Vec2[];
	loopEnds: int32[];
	tris: int32[];
}

function crossOf(a: Vec2, b: Vec2): float32 { return a.x * b.y - a.y * b.x; }

function triangleSign(p: Readonly<Span<Vec2>>, a: int32, b: int32, c: int32): int32 {
	const pa: Vec2 = p[a];
	const area: float32 = crossOf(vec2(p[b].x - pa.x, p[b].y - pa.y), vec2(p[c].x - pa.x, p[c].y - pa.y));
	return area > 0.0 ? 1 : (area < 0.0 ? -1 : 0);
}

struct TriangleSide {
	lo: int32;
	hi: int32;
	tri: int32;
	from: int32;
	to: int32;
}

struct BoundaryEdge {
	from: int32;
	to: int32;
}

function turnAngle(p: Readonly<Span<Vec2>>, e: BoundaryEdge, next: BoundaryEdge): float64 {
	const din: Vec2 = vec2(p[e.to].x - p[e.from].x, p[e.to].y - p[e.from].y);
	const dout: Vec2 = vec2(p[next.to].x - p[next.from].x, p[next.to].y - p[next.from].y);
	return Math.atan2(crossOf(din, dout) as float64, (din.x * dout.x + din.y * dout.y) as float64);
}

function positiveSweepBetween(from: Vec2, to: Vec2): float64 {
	const a: float64 = Math.atan2(crossOf(from, to) as float64, (from.x * to.x + from.y * to.y) as float64);
	return a < 0.0 ? a + 6.283185307179586 : a;
}

// Fringe the resolved region's boundary, never the input edges, as Skia f52da78e does
// (GrAATriangulator.cpp:154 removeNonBoundaryEdges, :586 extractBoundary).
export function fillBoundary(fill: FillTessellation): ResolvedFill {
	const p: Vec2[] = fill.positions;
	const triCount: int32 = (fill.triangles.length as int32) / 3;
	const signs: int32[] = [];
	const sides: TriangleSide[] = [];
	for (let t: int32 = 0; t < triCount; t++) {
		const a: int32 = fill.triangles[t * 3];
		const b: int32 = fill.triangles[t * 3 + 1];
		const c: int32 = fill.triangles[t * 3 + 2];
		signs.push(triangleSign(p, a, b, c));
		sides.push({ lo: a < b ? a : b, hi: a < b ? b : a, tri: t, from: a, to: b });
		sides.push({ lo: b < c ? b : c, hi: b < c ? c : b, tri: t, from: b, to: c });
		sides.push({ lo: c < a ? c : a, hi: c < a ? a : c, tri: t, from: c, to: a });
	}
	sides.sort((x, y) => x.lo != y.lo ? x.lo - y.lo : x.hi - y.hi);
	const runStart: int32[] = [];
	for (let i: int32 = 0; i < (sides.length as int32); i++) {
		if (i == 0 || sides[i].lo != sides[i - 1].lo || sides[i].hi != sides[i - 1].hi) {
			runStart.push(i);
		}
	}
	runStart.push(sides.length as int32);
	let settled: boolean = false;
	while (!settled) {
		settled = true;
		for (let r: int32 = 0; r + 1 < (runStart.length as int32); r++) {
			if (runStart[r + 1] - runStart[r] != 2) { continue; }
			const x: TriangleSide = sides[runStart[r]];
			const y: TriangleSide = sides[runStart[r] + 1];
			if ((signs[x.tri] == 0) == (signs[y.tri] == 0)) { continue; }
			const known: TriangleSide = signs[x.tri] != 0 ? x : y;
			const open: TriangleSide = signs[x.tri] != 0 ? y : x;
			const sameWay: boolean = known.from == open.from;
			signs[open.tri] = sameWay ? -signs[known.tri] : signs[known.tri];
			settled = false;
		}
	}
	const edges: BoundaryEdge[] = [];
	const used: boolean[] = [];
	const outgoing: int32[][] = [];
	for (let v: int32 = 0; v < (p.length as int32); v++) { outgoing.push([]); }
	for (let r: int32 = 0; r + 1 < (runStart.length as int32); r++) {
		if (runStart[r + 1] - runStart[r] != 1) { continue; }
		const side: TriangleSide = sides[runStart[r]];
		const sign: int32 = signs[side.tri];
		if (sign == 0) { continue; }
		const from: int32 = sign > 0 ? side.from : side.to;
		const to: int32 = sign > 0 ? side.to : side.from;
		outgoing[from].push(edges.length as int32);
		edges.push({ from: from, to: to });
		used.push(false);
	}
	const loops: int32[][] = [];
	for (let first: int32 = 0; first < (edges.length as int32); first++) {
		if (used[first]) { continue; }
		const loop: int32[] = [];
		let at: int32 = first;
		while (true) {
			used[at] = true;
			loop.push(edges[at].from);
			let next: int32 = -1;
			let best: float64 = -10.0;
			for (const k of outgoing[edges[at].to]) {
				const turn: float64 = turnAngle(p, edges[at], edges[k]);
				if (turn > best) {
					best = turn;
					next = k;
				}
			}
			if (next == first) { break; }
			if (next < 0 || used[next]) {
				console.log(`void2d: fill boundary broke at vertex ${edges[at].to}: the sweep's ` +
					"triangles do not close");
				unreachable;
			}
			at = next;
		}
		loops.push(loop);
	}
	let outer: int32 = -1;
	for (let k: int32 = 0; k < (loops.length as int32) && outer < 0; k++) {
		let area: float32 = 0.0;
		const loop: int32[] = loops[k];
		for (let i: int32 = 0; i < (loop.length as int32); i++) {
			area = area + crossOf(p[loop[i]], p[loop[(i + 1) % (loop.length as int32)]]);
		}
		if (area > 0.0) { outer = k; }
	}
	const points: Vec2[] = [];
	const loopEnds: int32[] = [];
	const corners: int32[][] = [];
	for (let v: int32 = 0; v < (p.length as int32); v++) { corners.push([]); }
	const prevOf: int32[] = [];
	const nextOf: int32[] = [];
	for (let j: int32 = 0; j < (loops.length as int32); j++) {
		const k: int32 = j == 0 ? outer : (j <= outer ? j - 1 : j);
		if (k < 0) { break; }
		const loop: int32[] = loops[k];
		const size: int32 = loop.length as int32;
		for (let i: int32 = 0; i < size; i++) {
			corners[loop[i]].push(points.length as int32);
			prevOf.push(loop[(i + size - 1) % size]);
			nextOf.push(loop[(i + 1) % size]);
			points.push(p[loop[i]]);
		}
		loopEnds.push(points.length as int32);
	}
	const interior: int32[] = [];
	for (let v: int32 = 0; v < (p.length as int32); v++) {
		interior.push(-1);
		if ((corners[v].length as int32) == 0) {
			interior[v] = points.length as int32;
			points.push(p[v]);
		}
	}
	const tris: int32[] = [];
	for (let t: int32 = 0; t < triCount; t++) {
		for (let c: int32 = 0; c < 3; c++) {
			const v: int32 = fill.triangles[t * 3 + c];
			const own: int32[] = corners[v];
			if ((own.length as int32) == 0) {
				tris.push(interior[v]);
				continue;
			}
			let pick: int32 = own[0];
			if ((own.length as int32) > 1) {
				const a: Vec2 = p[fill.triangles[t * 3 + (c + 1) % 3]];
				const b: Vec2 = p[fill.triangles[t * 3 + (c + 2) % 3]];
				const toward: Vec2 = vec2((a.x + b.x) * 0.5 - p[v].x, (a.y + b.y) * 0.5 - p[v].y);
				for (const corner of own) {
					const out: Vec2 = vec2(p[nextOf[corner]].x - p[v].x, p[nextOf[corner]].y - p[v].y);
					const back: Vec2 = vec2(p[prevOf[corner]].x - p[v].x, p[prevOf[corner]].y - p[v].y);
					if (positiveSweepBetween(out, toward) <= positiveSweepBetween(out, back)) {
						pick = corner;
						break;
					}
				}
			}
			tris.push(pick);
		}
	}
	return { points: points, loopEnds: loopEnds, tris: tris };
}

function outlineFill(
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

// h2d.Graphics arbitrary solid fill (convex shapes can use the cheaper fillConvex fan).
export function fillPolygon(
	this g: NodeRef,
	pts: Vec2[],
	color: Color,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillPolygon");
	outlineFill(target, true, pts, [pts.length as int32], rule, NO_UV, color);
	return g;
}

export function fillContours(
	this g: NodeRef,
	pts: Vec2[],
	loopEnds: int32[],
	color: Color,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillContours");
	outlineFill(target, true, pts, loopEnds, rule, NO_UV, color);
	return g;
}

export function fillContoursInto(
	target: GraphicsMesh, pts: Vec2[], loopEnds: int32[], color: Color, rule: FillRule,
): void {
	outlineFill(target, true, pts, loopEnds, rule, NO_UV, color);
}

export function fillContoursRampInto(
	target: GraphicsMesh, pts: Vec2[], loopEnds: int32[], rule: FillRule, map: UvMap,
	kind: GraphicsOpKind, count: int32, focal: Vec2, ramp: Readonly<Span<float32>>,
): void {
	const start: int32 = (target.mesh.length as int32) / 8;
	outlineFill(target, false, pts, loopEnds, rule, map, white);
	const vertices: int32 = (target.mesh.length as int32) / 8 - start;
	if (vertices == 0) { return; }
	const rampIndex: int32 = (target.ramps.length as int32) / GRADIENT_RAMP_FLOATS;
	for (const f of ramp) { target.ramps.push(f); }
	appendOp(target, kind, start, vertices, GradientSpace.Srgb, true, -1.0, white, white, white,
		count as float32, focal.x, focal.y, rampIndex as float32);
}

export function fillGradientPolygonStops(
	this g: NodeRef,
	pts: Vec2[],
	c0: Color,
	cMiddle: Color,
	c1: Color,
	middle: float32,
	angle: float32,
	space: GradientSpace,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillGradientPolygonStops");
	const m: int32 = pts.length as int32;
	if (m < 3) { return g; }
	const ax: float32 = cosf(angle);
	const ay: float32 = sinf(angle);
	let minP: float32 = pts[0].x * ax + pts[0].y * ay;
	let maxP: float32 = minP;
	for (let i: int32 = 1; i < m; i++) {
		const pp: float32 = pts[i].x * ax + pts[i].y * ay;
		if (pp < minP) { minP = pp; }
		if (pp > maxP) { maxP = pp; }
	}
	const span: float32 = maxP - minP;
	let map: UvMap = NO_UV;
	if (span > DEGENERATE_LEN) {
		map = { ux: ax / span, uy: ay / span, uc: -minP / span, vx: 0.0, vy: 0.0, vc: 0.0 };
	}
	const start: int32 = (target.mesh.length as int32) / 8;
	outlineFill(target, false, pts, [m], rule, map, white);
	const count: int32 = (target.mesh.length as int32) / 8 - start;
	if (count > 0) {
		appendOp(target, GraphicsOpKind.LinearGradient, start, count, space, true, middle,
			c0, cMiddle, c1, 0.0, 0.0, 0.0, 0.0);
	}
	return g;
}

export function fillGradientPolygon(
	this g: NodeRef,
	pts: Vec2[],
	c0: Color,
	c1: Color,
	angle: float32,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	return g.fillGradientPolygonStops(pts, c0, c1, c1, -1.0, angle, GradientSpace.Srgb, rule);
}
export function fillGradientPolygonOklab(
	this g: NodeRef,
	pts: Vec2[],
	c0: Color,
	c1: Color,
	angle: float32,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	return g.fillGradientPolygonStops(pts, c0, c1, c1, -1.0, angle, GradientSpace.Oklab, rule);
}

export function fillGradientRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	c1: Color,
	angle: float32,
): NodeRef {
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.fillGradientPolygon(pts, c0, c1, angle);
}

export function fillGradientRectOklab(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	c1: Color,
	angle: float32,
): NodeRef {
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.fillGradientPolygonStops(pts, c0, c1, c1, -1.0, angle, GradientSpace.Oklab);
}

export function fillGradientRectStops(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	cMiddle: Color,
	c1: Color,
	middle: float32,
	angle: float32,
	space: GradientSpace,
): NodeRef {
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.fillGradientPolygonStops(pts, c0, cMiddle, c1, middle, angle, space);
}

export function fillRadialGradientStops(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	c0: Color,
	cMiddle: Color,
	c1: Color,
	middle: float32,
	space: GradientSpace,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillRadialGradientStops");
	if (r <= 0.0) { return g; }
	const seg: int32 = circleSegs(r);
	const map: UvMap = { ux: 1.0 / r, uy: 0.0, uc: -cx / r, vx: 0.0, vy: 1.0 / r, vc: -cy / r };
	const start: int32 = (target.mesh.length as int32) / 8;
	contourFill(target, false, ellipsePoints(cx, cy, r, r, seg), [seg], fanTris(seg), map, white,
		EdgeLimit.Convex);
	const count: int32 = (target.mesh.length as int32) / 8 - start;
	appendOp(target, GraphicsOpKind.RadialGradient, start, count, space, true, middle,
		c0, cMiddle, c1, 0.0, 0.0, 0.0, 0.0);
	return g;
}

export function fillRadialGradient(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	cInner: Color,
	cOuter: Color,
): NodeRef {
	return g.fillRadialGradientStops(cx, cy, r, cInner, cOuter, cOuter, -1.0, GradientSpace.Srgb);
}

export function fillRadialGradientOklab(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	cInner: Color,
	cOuter: Color,
): NodeRef {
	return g.fillRadialGradientStops(cx, cy, r, cInner, cOuter, cOuter, -1.0, GradientSpace.Oklab);
}

function fillPatternRect(
	g: NodeRef,
	kind: GraphicsOpKind,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	c1: Color,
	p0: float32,
	p1: float32,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillPatternRect");
	const map: UvMap = { ux: 1.0, uy: 0.0, uc: -x, vx: 0.0, vy: 1.0, vc: -y };
	const start: int32 = (target.mesh.length as int32) / 8;
	contourFill(target, false, rectPoints(x, y, w, h), [4], RECT_TRIS, map, white,
		EdgeLimit.Parallel);
	const count: int32 = (target.mesh.length as int32) / 8 - start;
	appendOp(target, kind, start, count, GradientSpace.Srgb, false, -1.0,
		c0, c1, c1, p0, p1, 0.0, 0.0);
	return g;
}

export function fillSlashRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	background: Color,
	stripe: Color,
	spacing: float32,
	width: float32,
): NodeRef {
	return fillPatternRect(g, GraphicsOpKind.SlashPattern, x, y, w, h,
		background, stripe, spacing, width);
}

export function fillCheckerRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	a: Color,
	b: Color,
	cell: float32,
): NodeRef {
	return fillPatternRect(g, GraphicsOpKind.CheckerPattern, x, y, w, h,
		a, b, cell, 0.0);
}

// h2d.Graphics.drawTile — textured rect (tile mapped to the rect). Sets the node's view.
export function fillTexRect(
	this g: NodeRef,
	t: Tile,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTexRect");
	target.source = t.source;
	target.alphaPremultiplied = t.alphaPremultiplied;
	if (w == 0.0 || h == 0.0) { return g; }
	const du: float32 = (t.u1 - t.u0) / w;
	const dv: float32 = (t.v1 - t.v0) / h;
	const map: UvMap = { ux: du, uy: 0.0, uc: t.u0 - x * du, vx: 0.0, vy: dv, vc: t.v0 - y * dv };
	contourFill(target, true, rectPoints(x, y, w, h), [4], RECT_TRIS, map, color,
		EdgeLimit.Parallel);
	return g;
}

// h2d.Graphics.beginTileFill — fill an arbitrary shape with a tile; UV maps the tile
// across the shape from (originX,originY) over (tileW,tileH) px (REPEAT sampler tiles it).
// One view per Graphics node: don't mix textured + solid fills on the same node.
export function fillTexPolygon(
	this g: NodeRef,
	t: Tile,
	pts: Vec2[],
	originX: float32,
	originY: float32,
	tileW: float32,
	tileH: float32,
	color: Color,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTexPolygon");
	target.source = t.source;
	target.alphaPremultiplied = t.alphaPremultiplied;
	const du: float32 = (t.u1 - t.u0) / tileW;
	const dv: float32 = (t.v1 - t.v0) / tileH;
	const map: UvMap = {
		ux: du, uy: 0.0, uc: t.u0 - originX * du,
		vx: 0.0, vy: dv, vc: t.v0 - originY * dv,
	};
	outlineFill(target, true, pts, [pts.length as int32], rule, map, color);
	return g;
}

// Triangles three points at a time, each point with its own texture coordinate and colour,
// for meshes built elsewhere (particle trails). Sets the node's view; no edge fringe.
export function fillTexTriangles(this g: NodeRef, t: Tile, pts: Vec2[], uvs: Vec2[], colors: Color[]): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTexTriangles");
	const n: int32 = pts.length as int32;
	if (n % 3 != 0 || (uvs.length as int32) != n || (colors.length as int32) != n) {
		console.log(`void2d: fillTexTriangles got ${n} points, ${uvs.length} uvs, ${colors.length} colours; give one uv and colour per point, three points a triangle`);
		unreachable;
	}
	target.source = t.source;
	target.alphaPremultiplied = t.alphaPremultiplied;
	for (let k: int32 = 0; k < n; k++) { vtx(target, pts[k].x, pts[k].y, uvs[k].x, uvs[k].y, colors[k]); }
	return g;
}

export function fillCircle(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillCircle");
	const seg: int32 = circleSegs(r);
	contourFill(target, true, ellipsePoints(cx, cy, r, r, seg), [seg], fanTris(seg), NO_UV, color,
		EdgeLimit.Convex);
	return g;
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
	const hw: float32 = width * 0.5;
	// per-vertex outer offsets: butt at open ends, miter (clamped) at joints.
	const left: Corner[] = [];
	const right: Corner[] = [];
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
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.strokePoly(pts, width, color, true);
}

// h2d.Graphics.drawRoundedRect — convex perimeter (4 corner arcs + edges) → fan fill.
export function fillRoundedRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	radius: float32,
	color: Color,
): NodeRef {
	const maxR: float32 = (w < h ? w : h) * 0.5;
	let r: float32 = radius;
	if (r > maxR) { r = maxR; }
	if (r <= 0.0) { return g.fillRect(x, y, w, h, color); }
	const seg: int32 = arcSegs(r, TAU * 0.25);
	const pts: Vec2[] = [];
	cornerArc(pts, x + r,     y + r,     r, TAU * 0.5,  seg);
	cornerArc(pts, x + w - r, y + r,     r, TAU * 0.75, seg);
	cornerArc(pts, x + w - r, y + h - r, r, 0.0,        seg);
	cornerArc(pts, x + r,     y + h - r, r, TAU * 0.25, seg);
	return g.fillConvex(pts, color);
}

// h2d.Graphics.drawEllipse — fan from centre with independent x/y radii.
export function fillEllipse(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	rx: float32,
	ry: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillEllipse");
	const seg: int32 = arcSegs(rx > ry ? rx : ry, TAU);
	const pts: Vec2[] = ellipsePoints(cx, cy, rx, ry, seg);
	contourFill(target, true, pts, [seg], fanTris(seg), NO_UV, color, EdgeLimit.Convex);
	return g;
}

function isFullTurn(angleLength: float32): boolean {
	return angleLength >= TAU || angleLength <= -TAU;
}

// h2d.Graphics.drawPie — fan slice over [angleStart, angleStart+angleLength] (radians).
export function fillPie(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	angleStart: float32,
	angleLength: float32,
	color: Color,
): NodeRef {
	if (isFullTurn(angleLength)) { return g.fillCircle(cx, cy, r, color); }
	const target: GraphicsMesh = meshOf(g, "fillPie");
	if (angleLength == 0.0) { return g; }
	const seg: int32 = arcSegs(r, angleLength);
	const step: float32 = angleLength / (seg as float32);
	const pts: Vec2[] = [vec2(cx, cy)];
	for (let i: int32 = 0; i <= seg; i++) {
		const a: float32 = angleStart + step * (i as float32);
		pts.push(vec2(cx + cosf(a) * r, cy + sinf(a) * r));
	}
	contourFill(target, true, pts, [seg + 2], fanTris(seg + 2), NO_UV, color, EdgeLimit.Convex);
	return g;
}

// h2d.Graphics.drawPieInner — annular sector (ring slice) between innerR and outerR.
export function fillRing(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	outerR: float32,
	innerR: float32,
	angleStart: float32,
	angleLength: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillRing");
	const full: boolean = isFullTurn(angleLength);
	const sweep: float32 = full ? TAU : angleLength;
	const seg: int32 = arcSegs(outerR, sweep);
	const step: float32 = sweep / (seg as float32);
	const rim: int32 = full ? seg : seg + 1;
	const pts: Vec2[] = [];
	for (let i: int32 = 0; i < rim; i++) {
		const a: float32 = angleStart + step * (i as float32);
		pts.push(vec2(cx + cosf(a) * outerR, cy + sinf(a) * outerR));
	}
	for (let i: int32 = rim - 1; i >= 0; i--) {
		const a: float32 = angleStart + step * (i as float32);
		pts.push(vec2(cx + cosf(a) * innerR, cy + sinf(a) * innerR));
	}
	const tris: int32[] = [];
	for (let i: int32 = 0; i < seg; i++) {
		const next: int32 = (i + 1) % rim;
		const inner: int32 = rim + (rim - 1 - i);
		const innerNext: int32 = rim + (rim - 1 - next);
		tris.push(inner);
		tris.push(i);
		tris.push(next);
		tris.push(inner);
		tris.push(next);
		tris.push(innerNext);
	}
	const loops: int32[] = full ? [rim, rim * 2] : [rim * 2];
	contourFill(target, true, pts, loops, tris, NO_UV, color, EdgeLimit.Ring);
	return g;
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
