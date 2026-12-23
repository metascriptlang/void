// meshoptimizer 67a14bf, src/simplifier.cpp (../meshSimplify.ms): which vertices share a position,
// which edges are open, and which connected parts the triangles make.
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { Vec3 } from "../../math/math3d";
import { floatBits } from "../../void2d/floatBits";
import { VertexRows } from "../modelMesh/vertexRows";

export const NONE: int32 = -1;

export enum VertexKind {
	Manifold,
	Seam,
	Locked,
}

// The two other corners of every triangle around a vertex, from offsets[v] to offsets[v + 1].
export struct EdgeAdjacency {
	offsets: Vec<int32>;
	next: Vec<int32>;
	prev: Vec<int32>;
}

// `remap` is the first vertex at the same position; `wedge` goes round all of them.
export struct PositionWelds {
	remap: Vec<int32>;
	wedge: Vec<int32>;
}

// The open edge that leaves a vertex and the one that reaches it: NONE without one, the vertex
// itself when it has more.
export struct VertexKinds {
	kinds: Vec<VertexKind>;
	loop: Vec<int32>;
	loopback: Vec<int32>;
}

export struct MeshParts {
	ofVertex: Vec<int32>;
	errors: Vec<float32>;
	smallest: float32;
}

export function adjacencyOf(
	indices: Readonly<Span<int32>>, vertexCount: int32, remap: Readonly<Span<int32>>,
): EdgeAdjacency {
	const count = indices.length as int32;
	let offsets: Vec<int32> = new Array(vertexCount + 1);
	let next: Vec<int32> = new Array(count);
	let prev: Vec<int32> = new Array(count);
	for (const index of indices) { offsets[remap[index] + 1]++; }
	let offset: int32 = 0;
	for (let v = 1; v <= vertexCount; v++) {
		const edges: int32 = offsets[v];
		offsets[v] = offset;
		offset += edges;
	}
	for (let i = 0; i < count; i += 3) {
		const a: int32 = remap[indices[i]];
		const b: int32 = remap[indices[i + 1]];
		const c: int32 = remap[indices[i + 2]];
		next[offsets[a + 1]] = b;
		prev[offsets[a + 1]] = c;
		offsets[a + 1]++;
		next[offsets[b + 1]] = c;
		prev[offsets[b + 1]] = a;
		offsets[b + 1]++;
		next[offsets[c + 1]] = a;
		prev[offsets[c + 1]] = b;
		offsets[c + 1]++;
	}
	return { offsets: move offsets, next: move next, prev: move prev };
}

export function weldsOf(positions: Readonly<Span<Vec3>>): PositionWelds {
	const count = positions.length as int32;
	const rows = new VertexRows(3);
	let first: Vec<int32> = [];
	let remap: Vec<int32> = new Array(count);
	let wedge: Vec<int32> = new Array(count);
	let row: Vec<uint32> = [0, 0, 0];
	for (let v = 0; v < count; v++) {
		const p: Vec3 = positions[v];
		row[0] = floatBits(p.x == 0.0 ? 0.0 : p.x);
		row[1] = floatBits(p.y == 0.0 ? 0.0 : p.y);
		row[2] = floatBits(p.z == 0.0 ? 0.0 : p.z);
		const place: int32 = rows.indexOf(row);
		if (place == first.length) { first.push(v); }
		remap[v] = first[place];
		wedge[v] = v;
	}
	for (let v = 0; v < count; v++) {
		const r: int32 = remap[v];
		if (r == v) { continue; }
		wedge[v] = wedge[r];
		wedge[r] = v;
	}
	return { remap: move remap, wedge: move wedge };
}

function hasEdge(adjacency: Readonly<EdgeAdjacency>, a: int32, b: int32): boolean {
	for (let i = adjacency.offsets[a]; i < adjacency.offsets[a + 1]; i++) {
		if (adjacency.next[i] == b) { return true; }
	}
	return false;
}

function isSeam(
	v: int32, remap: Readonly<Span<int32>>, wedge: Readonly<Span<int32>>,
	inward: Readonly<Span<int32>>, outward: Readonly<Span<int32>>,
): boolean {
	const w: int32 = wedge[v];
	if (inward[v] == NONE || inward[v] == v || outward[v] == NONE || outward[v] == v ||
		inward[w] == NONE || inward[w] == w || outward[w] == NONE || outward[w] == w) {
		return false;
	}
	return remap[inward[v]] == remap[outward[w]] && remap[outward[v]] == remap[inward[w]] &&
		remap[inward[v]] != remap[outward[v]];
}

// `adjacency` is of the vertices themselves, not of their welds. A vertex on the border is Locked,
// the reference's meshopt_SimplifyLockBorder.
export function kindsOf(
	adjacency: Readonly<EdgeAdjacency>, welds: Readonly<PositionWelds>,
): VertexKinds {
	const count = welds.remap.length as int32;
	let inward: Vec<int32> = new Array(count);
	let outward: Vec<int32> = new Array(count);
	let kinds: Vec<VertexKind> = [];
	for (let v = 0; v < count; v++) { inward[v] = NONE; outward[v] = NONE; }
	for (let v = 0; v < count; v++) {
		for (let i = adjacency.offsets[v]; i < adjacency.offsets[v + 1]; i++) {
			const target: int32 = adjacency.next[i];
			if (target == v) {
				inward[v] = v;
				outward[v] = v;
			} else if (!hasEdge(adjacency, target, v)) {
				inward[target] = inward[target] == NONE ? v : target;
				outward[v] = outward[v] == NONE ? target : v;
			}
		}
	}
	for (let v = 0; v < count; v++) {
		if (welds.remap[v] != v) { kinds.push(kinds[welds.remap[v]]); continue; }
		const from: int32 = inward[v];
		const to: int32 = outward[v];
		const w: int32 = welds.wedge[v];
		if (w == v && from == NONE && to == NONE) { kinds.push(VertexKind.Manifold); continue; }
		const seam: boolean = w == v ?
			from != NONE && to != NONE && welds.remap[from] == welds.remap[to] && from != v :
			welds.wedge[w] == v && isSeam(v, welds.remap, welds.wedge, inward, outward);
		kinds.push(seam ? VertexKind.Seam : VertexKind.Locked);
	}
	return { kinds: move kinds, loop: move outward, loopback: move inward };
}

function rootOf(parents: Span<int32>, from: int32): int32 {
	let index: int32 = from;
	while (index != parents[index]) {
		parents[index] = parents[parents[index]];
		index = parents[index];
	}
	return index;
}

// Each part's error is the square of the radius around its vertices' mean.
export function partsOf(
	indices: Readonly<Span<int32>>, positions: Readonly<Span<Vec3>>, remap: Readonly<Span<int32>>,
): MeshParts {
	const count = positions.length as int32;
	let parents: Vec<int32> = [];
	for (let v = 0; v < count; v++) { parents.push(v); }
	for (let i = 0; i < indices.length; i += 3) {
		for (let e = 0; e < 3; e++) {
			const a: int32 = rootOf(parents, remap[indices[i + e]]);
			const b: int32 = rootOf(parents, remap[indices[i + (e + 1) % 3]]);
			if (a != b) { parents[Math.max(a, b)] = Math.min(a, b); }
		}
	}
	let ofVertex: Vec<int32> = [];
	let middles: Vec<Vec3> = [];
	let weights: Vec<float32> = [];
	for (let v = 0; v < count; v++) {
		const root: int32 = rootOf(parents, remap[v]);
		if (root == v) {
			ofVertex.push(middles.length as int32);
			middles.push({ x: 0.0, y: 0.0, z: 0.0 });
			weights.push(0.0);
		} else {
			ofVertex.push(ofVertex[root]);
		}
		const part: int32 = ofVertex[v];
		middles[part] = middles[part] + positions[v];
		weights[part] += 1.0;
	}
	let errors: Vec<float32> = [];
	for (let part = 0; part < middles.length; part++) {
		middles[part] = middles[part].scaled(1.0 / weights[part]);
		errors.push(0.0);
	}
	for (let v = 0; v < count; v++) {
		const away: Vec3 = positions[v] - middles[ofVertex[v]];
		const square: float32 = away.x * away.x + away.y * away.y + away.z * away.z;
		errors[ofVertex[v]] = Math.max(errors[ofVertex[v]], square);
	}
	let smallest: float32 = Infinity;
	for (const error of errors) { smallest = Math.min(smallest, error); }
	return { ofVertex: move ofVertex, errors: move errors, smallest };
}
