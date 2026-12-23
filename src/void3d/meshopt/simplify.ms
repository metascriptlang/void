// meshoptimizer 67a14bf, src/simplifier.cpp (../meshSimplify.ms): meshopt_simplify with its
// LockBorder and Prune options. Edges collapse onto one of their ends, those that move the surface
// least first, so every vertex that is left is one of the mesh's own.
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { Vec3 } from "../../math/math3d";
import { floatBits } from "../../void2d/floatBits";
import { Quadric, addQuadric, errorAt, ofPoint, ofTriangle, ofTriangleEdge, zero } from "./quadric";
import {
	EdgeAdjacency, MeshParts, NONE, PositionWelds, VertexKind, VertexKinds,
	adjacencyOf, kindsOf, partsOf, weldsOf,
} from "./simplifyTopology";

struct Collapse {
	from: int32;
	to: int32;
	either: boolean;
	error: float32;
}

struct Surface {
	positions: Vec<Vec3>;
	welds: PositionWelds;
	kinds: VertexKinds;
	quadrics: Vec<Quadric>;
}

const REGULARIZE: float32 = 0.0000001;
const SEAM_WEIGHT: float32 = 0.5;
const ERROR_STEP: float32 = 1.5;
const SORT_BINS: int32 = 2560;

// Scaled to the unit cube, for the error to be a share of the mesh's size.
function rescaled(positions: Readonly<Span<Vec3>>): Vec<Vec3> {
	let low: Vec3 = positions[0];
	let high: Vec3 = positions[0];
	for (const p of positions) {
		low = { x: Math.min(low.x, p.x), y: Math.min(low.y, p.y), z: Math.min(low.z, p.z) };
		high = { x: Math.max(high.x, p.x), y: Math.max(high.y, p.y), z: Math.max(high.z, p.z) };
	}
	const extent: float32 = Math.max(high.x - low.x, Math.max(high.y - low.y, high.z - low.z));
	const one: float32 = 1.0;
	const scale: float32 = extent == 0.0 ? 0.0 : one / extent;
	let out: Vec<Vec3> = [];
	for (const p of positions) { out.push((p - low).scaled(scale)); }
	return move out;
}

function onLoop(kinds: Readonly<VertexKinds>, a: int32, b: int32): boolean {
	return (kinds.kinds[a] != VertexKind.Seam || kinds.loop[a] == b) &&
		(kinds.kinds[b] != VertexKind.Seam || kinds.loopback[b] == a);
}

function quadricsOf(
	indices: Readonly<Span<int32>>, positions: Readonly<Span<Vec3>>,
	remap: Readonly<Span<int32>>, kinds: Readonly<VertexKinds>,
): Vec<Quadric> {
	let quadrics: Vec<Quadric> = [];
	for (const _p of positions) { quadrics.push(Quadric.zero()); }
	const count = indices.length as int32;
	for (let i = 0; i < count; i += 3) {
		const face: Quadric = Quadric.ofTriangle(
			positions[indices[i]], positions[indices[i + 1]], positions[indices[i + 2]], 1.0);
		for (let e = 0; e < 3; e++) { addQuadric(quadrics[remap[indices[i + e]]], face); }
	}
	for (let v = 0; v < quadrics.length; v++) {
		if (remap[v] != v) { continue; }
		addQuadric(quadrics[v], Quadric.ofPoint(positions[v], quadrics[v].w * REGULARIZE));
	}
	for (let i = 0; i < count; i += 3) {
		for (let e = 0; e < 3; e++) {
			const a: int32 = indices[i + e];
			const b: int32 = indices[i + (e + 1) % 3];
			const c: int32 = indices[i + (e + 2) % 3];
			const ka: VertexKind = kinds.kinds[a];
			const kb: VertexKind = kinds.kinds[b];
			if (ka == VertexKind.Manifold || kb == VertexKind.Manifold ||
				(ka != VertexKind.Seam && kb != VertexKind.Seam) || !onLoop(kinds, a, b)) {
				continue;
			}
			let edge: Quadric =
				Quadric.ofTriangleEdge(positions[a], positions[b], positions[c], SEAM_WEIGHT);
			let face: Quadric =
				Quadric.ofTriangle(positions[a], positions[b], positions[c], SEAM_WEIGHT);
			face.w = 0.0;
			addQuadric(edge, face);
			addQuadric(quadrics[remap[a]], edge);
			addQuadric(quadrics[remap[b]], edge);
		}
	}
	return move quadrics;
}

function canCollapse(from: VertexKind, to: VertexKind): boolean {
	return from == VertexKind.Manifold || (from == VertexKind.Seam && to != VertexKind.Manifold);
}

// Every edge once, since with the border locked each that can collapse has its opposite.
function collapsesOf(
	indices: Readonly<Span<int32>>, remap: Readonly<Span<int32>>, kinds: Readonly<VertexKinds>,
): Vec<Collapse> {
	let found: Vec<Collapse> = [];
	for (let i = 0; i < indices.length; i += 3) {
		for (let e = 0; e < 3; e++) {
			const a: int32 = indices[i + e];
			const b: int32 = indices[i + (e + 1) % 3];
			if (remap[b] >= remap[a]) { continue; }
			const ka: VertexKind = kinds.kinds[a];
			const kb: VertexKind = kinds.kinds[b];
			const forth: boolean = canCollapse(ka, kb);
			const back: boolean = canCollapse(kb, ka);
			if (!forth && !back) { continue; }
			if (ka != VertexKind.Manifold && kb != VertexKind.Manifold && !onLoop(kinds, a, b)) {
				continue;
			}
			found.push({
				from: forth ? a : b, to: forth ? b : a, either: forth && back, error: 0.0,
			});
		}
	}
	return move found;
}

function rank(ref collapses: Vec<Collapse>, surface: Readonly<Surface>): void {
	for (let i = 0; i < collapses.length; i++) {
		const from: int32 = collapses[i].from;
		const to: int32 = collapses[i].to;
		collapses[i].error =
			surface.quadrics[surface.welds.remap[from]].errorAt(surface.positions[to]);
		if (!collapses[i].either) { continue; }
		const back: float32 =
			surface.quadrics[surface.welds.remap[to]].errorAt(surface.positions[from]);
		if (back >= collapses[i].error) { continue; }
		collapses[i].from = to;
		collapses[i].to = from;
		collapses[i].error = back;
	}
}

function binOf(error: float32): int32 {
	return Math.min(((floatBits(error) << 1) >> 20) as int32, SORT_BINS - 1);
}

// By the top 12 bits of the error, a counting sort.
function orderOf(collapses: Readonly<Span<Collapse>>): Vec<int32> {
	let starts: Vec<int32> = new Array(SORT_BINS + 1);
	for (const collapse of collapses) { starts[binOf(collapse.error) + 1]++; }
	for (let bin = 1; bin <= SORT_BINS; bin++) { starts[bin] += starts[bin - 1]; }
	let order: Vec<int32> = new Array(collapses.length as int32);
	for (let i = 0; i < collapses.length; i++) {
		const bin: int32 = binOf(collapses[i].error);
		order[starts[bin]] = i;
		starts[bin]++;
	}
	return move order;
}

function flips(a: Vec3, b: Vec3, from: Vec3, to: Vec3): boolean {
	const u: Vec3 = b - a;
	const v: Vec3 = from - a;
	const w: Vec3 = to - a;
	const before: Vec3 = {
		x: u.y * v.z - u.z * v.y, y: u.z * v.x - u.x * v.z, z: u.x * v.y - u.y * v.x,
	};
	const after: Vec3 = {
		x: u.y * w.z - u.z * w.y, y: u.z * w.x - u.x * w.z, z: u.x * w.y - u.y * w.x,
	};
	const both: float32 = before.x * after.x + before.y * after.y + before.z * after.z;
	const own: float32 = before.x * before.x + before.y * before.y + before.z * before.z;
	const moved: float32 = after.x * after.x + after.y * after.y + after.z * after.z;
	const quarter: float32 = 0.25;
	return both <= quarter * (Math.sqrt(own * moved) as float32);
}

function flipsTriangles(
	surface: Readonly<Surface>, adjacency: Readonly<EdgeAdjacency>, moved: Readonly<Span<int32>>,
	from: int32, to: int32,
): boolean {
	for (let i = adjacency.offsets[from]; i < adjacency.offsets[from + 1]; i++) {
		const a: int32 = moved[adjacency.next[i]];
		const b: int32 = moved[adjacency.prev[i]];
		if (a == to || b == to || surface.welds.remap[a] == surface.welds.remap[b]) { continue; }
		if (flips(surface.positions[a], surface.positions[b], surface.positions[from],
			surface.positions[to])) {
			return true;
		}
	}
	return false;
}

// One pass: no vertex takes part in two collapses, because the errors are not ranked again within
// it. `moved` receives where each vertex went; the largest error made is returned, -1 for no
// collapse.
function collapse(
	surface: Readonly<Surface>, adjacency: Readonly<EdgeAdjacency>,
	collapses: Readonly<Span<Collapse>>, ref moved: Vec<int32>, goal: int32, limit: float32,
	reached: float32,
): float32 {
	const order: Vec<int32> = orderOf(collapses);
	let locked: Vec<boolean> = new Array(moved.length as int32);
	let largest: float32 = reached;
	let edgeGoal: int32 = goal / 2;
	let removed: int32 = 0;
	for (const at of order) {
		const next: Collapse = collapses[at];
		if (next.error > limit || removed >= goal) { break; }
		let enough: float32 = Infinity;
		if (edgeGoal < collapses.length) { enough = ERROR_STEP * collapses[order[edgeGoal]].error; }
		if (next.error > enough && next.error > largest && removed > goal / 6) { break; }
		const from: int32 = surface.welds.remap[next.from];
		const to: int32 = surface.welds.remap[next.to];
		if (locked[from] || locked[to]) { continue; }
		if (flipsTriangles(surface, adjacency, moved, from, to)) { edgeGoal++; continue; }
		moved[next.from] = next.to;
		if (surface.kinds.kinds[next.from] == VertexKind.Seam) {
			const pair: int32 = surface.welds.wedge[next.from];
			const target: int32 = surface.kinds.loop[next.from] == next.to ?
				surface.kinds.loopback[pair] : surface.kinds.loop[pair];
			moved[pair] = target == NONE ? surface.welds.wedge[next.to] : target;
		}
		locked[from] = true;
		locked[to] = true;
		removed += 2;
		largest = Math.max(largest, next.error);
	}
	return removed == 0 ? -1.0 : largest;
}

function followLoop(ref loop: Vec<int32>, moved: Readonly<Span<int32>>): void {
	for (let v = 0; v < loop.length; v++) {
		const to: int32 = loop[v];
		if (to == NONE) { continue; }
		const end: int32 = moved[to];
		if (end != v) { loop[v] = end; continue; }
		loop[v] = loop[to] == NONE ? NONE : moved[loop[to]];
	}
}

function without(
	indices: Readonly<Span<int32>>, moved: Readonly<Span<int32>>, remap: Readonly<Span<int32>>,
): Vec<int32> {
	let kept: Vec<int32> = [];
	for (let i = 0; i < indices.length; i += 3) {
		const a: int32 = moved[indices[i]];
		const b: int32 = moved[indices[i + 1]];
		const c: int32 = moved[indices[i + 2]];
		if (remap[a] == remap[b] || remap[a] == remap[c] || remap[b] == remap[c]) { continue; }
		kept.push(a);
		kept.push(b);
		kept.push(c);
	}
	return move kept;
}

function pruned(
	indices: Readonly<Span<int32>>, ref parts: MeshParts, cutoff: float32,
): Vec<int32> {
	let kept: Vec<int32> = [];
	let smallest: float32 = Infinity;
	for (let i = 0; i < indices.length; i += 3) {
		const error: float32 = parts.errors[parts.ofVertex[indices[i]]];
		if (error <= cutoff) { continue; }
		smallest = Math.min(smallest, error);
		for (let e = 0; e < 3; e++) { kept.push(indices[i + e]); }
	}
	parts.smallest = smallest;
	return move kept;
}

// The triangles that are left when their indices come down to `target`, or when the next one would
// move the surface further than `maxError` of the mesh's largest side.
export function simplifiedIndices(
	indices: Readonly<Span<int32>>, positions: Readonly<Span<Vec3>>, target: int32,
	maxError: float32,
): Vec<int32> {
	let left: Vec<int32> = [...indices];
	if (left.length <= target || positions.length == 0) { return move left; }
	const count = positions.length as int32;
	let own: Vec<int32> = [];
	for (let v = 0; v < count; v++) { own.push(v); }
	const welds: PositionWelds = weldsOf(positions);
	const kinds: VertexKinds = kindsOf(adjacencyOf(left, count, own), welds);
	const scaled: Vec<Vec3> = rescaled(positions);
	const quadrics: Vec<Quadric> = quadricsOf(left, scaled, welds.remap, kinds);
	let surface: Surface = { positions: scaled, welds: welds, kinds: kinds, quadrics: quadrics };
	let parts: MeshParts = partsOf(left, surface.positions, surface.welds.remap);
	const limit: float32 = maxError * maxError;
	let reached: float32 = 0.0;
	while (left.length > target) {
		const adjacency: EdgeAdjacency = adjacencyOf(left, count, surface.welds.remap);
		let collapses: Vec<Collapse> = collapsesOf(left, surface.welds.remap, surface.kinds);
		if (collapses.length == 0) { break; }
		rank(collapses, surface);
		let moved: Vec<int32> = [...own];
		const goal: int32 = ((left.length as int32) - target) / 3;
		const error: float32 =
			collapse(surface, adjacency, collapses, moved, goal, limit, reached);
		if (error < 0.0) { break; }
		reached = error;
		for (let v = 0; v < count; v++) {
			if (moved[v] == v || surface.welds.remap[v] != v) { continue; }
			addQuadric(surface.quadrics[surface.welds.remap[moved[v]]], surface.quadrics[v]);
		}
		followLoop(surface.kinds.loop, moved);
		followLoop(surface.kinds.loopback, moved);
		left = without(left, moved, surface.welds.remap);
		if (left.length > target && parts.smallest <= reached) {
			left = pruned(left, parts, reached);
		}
	}
	let stale: boolean = true;
	while (left.length > target && parts.smallest <= limit) {
		const before = left.length;
		left = pruned(left, parts, Math.min(parts.smallest * ERROR_STEP, limit));
		if (left.length == before && !stale) { break; }
		stale = false;
	}
	return move left;
}
