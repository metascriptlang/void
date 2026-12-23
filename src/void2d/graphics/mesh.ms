import { NodeRef, GraphicsMesh, DrawKind, Changed } from "../node";
import { Vec2, Color, vec2, rgba } from "../types";
import { EDGE_FLOATS, FRINGE_HALF_WIDTH } from "../draw";
import { beginMeshVertex } from "./records";

export const NO_NORMAL: Vec2 = vec2(0.0, 0.0);

export struct UvMap {
	ux: float32;
	uy: float32;
	uc: float32;
	vx: float32;
	vy: float32;
	vc: float32;
}

export const NO_UV: UvMap = { ux: 0.0, uy: 0.0, uc: 0.0, vx: 0.0, vy: 0.0, vc: 0.0 };

export struct Corner {
	p: Vec2;
	before: Vec2;
	after: Vec2;
	limitBefore: float32;
	limitAfter: float32;
}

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

export function vtx(
	n: GraphicsMesh, x: float32, y: float32, u: float32, v: float32, c: Color,
): void {
	beginMeshVertex(n);
	rawVtx(n, x, y, u, v, c);
}
export function tri(n: GraphicsMesh, a: Vec2, b: Vec2, c: Vec2, color: Color): void {
	vtx(n, a.x, a.y, 0.0, 0.0, color);
	vtx(n, b.x, b.y, 0.0, 0.0, color);
	vtx(n, c.x, c.y, 0.0, 0.0, color);
}

function mapU(map: UvMap, p: Vec2): float32 { return map.ux * p.x + map.uy * p.y + map.uc; }
function mapV(map: UvMap, p: Vec2): float32 { return map.vx * p.x + map.vy * p.y + map.vc; }

export function plainVtx(n: GraphicsMesh, counted: boolean, p: Vec2, map: UvMap, c: Color): void {
	if (counted) { beginMeshVertex(n); }
	rawVtx(n, p.x, p.y, mapU(map, p), mapV(map, p), c);
}

export function edgeVtx(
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

export function fringeQuad(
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

export function meshOf(g: NodeRef, call: string): GraphicsMesh {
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
