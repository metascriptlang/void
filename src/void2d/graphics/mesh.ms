import { NodeRef, GraphicsMesh, DrawKind, Changed, NOT_PLACED } from "../node";
import { Vec2, Color, vec2, rgba } from "../types";
import { EDGE_FLOATS, FRINGE_HALF_WIDTH } from "../draw";
import { countMeshIndex } from "./records";
import { stop } from "../stop";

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

function storeVertex(n: GraphicsMesh, p: Vec2, map: UvMap, c: Color): int32 {
	const index: int32 = (n.mesh.length as int32) / 8;
	n.mesh.push(p.x);
	n.mesh.push(p.y);
	n.mesh.push(map.ux * p.x + map.uy * p.y + map.uc);
	n.mesh.push(map.vx * p.x + map.vy * p.y + map.vc);
	n.mesh.push(c.r);
	n.mesh.push(c.g);
	n.mesh.push(c.b);
	n.mesh.push(c.a);
	n.stale = true;
	return index;
}

function nameVertex(n: GraphicsMesh, counted: boolean, index: int32): void {
	if (counted) { countMeshIndex(n); }
	n.indices.push(index);
}

function storePlainVertex(n: GraphicsMesh, p: Vec2, map: UvMap, c: Color): int32 {
	const index: int32 = storeVertex(n, p, map, c);
	for (let k: int32 = 0; k < EDGE_FLOATS; k++) { n.edges.push(0.0 as float32); }
	return index;
}

export function vtx(
	n: GraphicsMesh, x: float32, y: float32, u: float32, v: float32, c: Color,
): void {
	nameVertex(n, true, storePlainVertex(n, vec2(x, y), { ...NO_UV, uc: u, vc: v }, c));
}

// Which stored vertex each of `count` points became, -1 until a triangle names it.
export function unstored(count: int32): int32[] {
	const slots: int32[] = [];
	for (let k: int32 = 0; k < count; k++) { slots.push(-1); }
	return slots;
}

export function plainVtx(
	n: GraphicsMesh, counted: boolean, slots: int32[], k: int32, p: Vec2, map: UvMap, c: Color,
): void {
	if (slots[k] < 0) { slots[k] = storePlainVertex(n, p, map, c); }
	nameVertex(n, counted, slots[k]);
}

// One outline's corners and the vertices stored for them: `inner` in the fill's colour half a device
// pixel inside the edge, `outer` clear and as far outside.
export interface Rim {
	corners: Corner[];
	inner: int32[];
	outer: int32[];
}

export function rimOf(corners: Corner[]): Rim {
	const count: int32 = corners.length as int32;
	return { corners: corners, inner: unstored(count), outer: unstored(count) };
}

function storeEdgeVertex(
	n: GraphicsMesh, corner: Corner, map: UvMap, c: Color, shift: float32,
): int32 {
	const index: int32 = storeVertex(n, corner.p, map, c);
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
	return index;
}

export function bodyVtx(
	n: GraphicsMesh, counted: boolean, rim: Rim, k: int32, map: UvMap, c: Color,
): void {
	if (rim.inner[k] < 0) {
		rim.inner[k] = storeEdgeVertex(n, rim.corners[k], map, c, -FRINGE_HALF_WIDTH);
	}
	nameVertex(n, counted, rim.inner[k]);
}

function clearVtx(
	n: GraphicsMesh, counted: boolean, rim: Rim, k: int32, map: UvMap, c: Color,
): void {
	if (rim.outer[k] < 0) {
		rim.outer[k] = storeEdgeVertex(
			n, rim.corners[k], map, rgba(c.r, c.g, c.b, 0.0), FRINGE_HALF_WIDTH,
		);
	}
	nameVertex(n, counted, rim.outer[k]);
}

export function fringeQuad(
	n: GraphicsMesh, counted: boolean, from: Rim, a: int32, to: Rim, b: int32, map: UvMap,
	color: Color,
): void {
	bodyVtx(n, counted, from, a, map, color);
	clearVtx(n, counted, from, a, map, color);
	bodyVtx(n, counted, to, b, map, color);
	clearVtx(n, counted, from, a, map, color);
	clearVtx(n, counted, to, b, map, color);
	bodyVtx(n, counted, to, b, map, color);
}

export function meshOf(g: NodeRef, call: string): GraphicsMesh {
	const i: int32 = g.liveRow(call);
	const kind: DrawKind = g.scene.kinds[i];
	if (kind !== DrawKind.Graphics) {
		stop(`${call} asked of a ${kind.toString()} node; only a Graphics has a mesh`);
	}
	g.scene.markChanged(i, Changed.Content);
	const target: GraphicsMesh = g.scene.meshes[g.scene.payloads[i]];
	target.placed = NOT_PLACED;
	return target;
}

export function setAntialias(this g: NodeRef, on: boolean): NodeRef {
	const target: GraphicsMesh = meshOf(g, "setAntialias");
	target.antialias = on;
	return g;
}
