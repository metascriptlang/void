import { lengthOf, Real3, real3 } from "../modelMath";
import { faceCount, ModelMesh } from "./mesh";
import { areaOf } from "./triangulate";

// Which faces a normal is shared across: those that meet at an edge and hold the same group, or
// share a bit of it when groups are masks, or whose edge is marked smooth. Neither given leaves
// every face flat.
export struct Smoothing {
	// Per face, 0 for none.
	groups: Vec<int32>;
	masks: boolean;
	// Per corner: 1 when the edge from it to the next corner is smooth.
	edges: Vec<uint8>;
}

function edgeKey(mesh: ModelMesh, corner: int32, next: int32): uint64 {
	const a = mesh.corners[corner];
	const b = mesh.corners[next];
	return ((Math.min(a, b) as uint64) << 32) | (Math.max(a, b) as uint64);
}

function rootOf(ref roots: Vec<int32>, corner: int32): int32 {
	let at = corner;
	while (roots[at] != at) {
		roots[at] = roots[roots[at]];
		at = roots[at];
	}
	return at;
}

function join(ref roots: Vec<int32>, a: int32, b: int32): void {
	const root = rootOf(roots, a);
	roots[root] = rootOf(roots, b);
}

function sameGroup(smoothing: Smoothing, face: int32, other: int32): boolean {
	const a = smoothing.groups[face];
	const b = smoothing.groups[other];
	return smoothing.masks ? (a & b) != 0 : a != 0 && a == b;
}

function smoothEdges(mesh: ModelMesh, smoothing: Smoothing): Map<uint64, boolean> {
	const smooth = new Map<uint64, boolean>();
	if (smoothing.edges.length == 0) { return smooth; }
	for (let face = 0; face < mesh.faceCount(); face++) {
		const from = mesh.faces[face];
		const to = mesh.faces[face + 1];
		for (let corner = from; corner < to; corner++) {
			if (smoothing.edges[corner] == 0) { continue; }
			smooth.set(edgeKey(mesh, corner, corner + 1 < to ? corner + 1 : from), true);
		}
	}
	return smooth;
}

// xyz per corner: the faces around the point that are smooth with the corner's own, each by its
// area.
export function smoothedNormals(mesh: ModelMesh, smoothing: Smoothing): Vec<float32> {
	const cornerCount = mesh.corners.length as int32;
	const byEdge = smoothing.edges.length > 0;
	const byGroup = smoothing.groups.length > 0;
	const smooth = smoothEdges(mesh, smoothing);
	let roots: Vec<int32> = new Array(cornerCount);
	let faceOf: Vec<int32> = new Array(cornerCount);
	const firstOn = new Map<uint64, int32>();
	for (let corner = 0; corner < cornerCount; corner++) { roots[corner] = corner; }
	for (let face = 0; face < mesh.faceCount(); face++) {
		const from = mesh.faces[face];
		const to = mesh.faces[face + 1];
		for (let corner = from; corner < to; corner++) {
			faceOf[corner] = face;
			if (!byEdge && !byGroup) { continue; }
			const next = corner + 1 < to ? corner + 1 : from;
			const key = edgeKey(mesh, corner, next);
			const other = firstOn.get(key);
			if (other === null) { firstOn.set(key, corner); continue; }
			const shared = byEdge ? smooth.has(key) : sameGroup(smoothing, face, faceOf[other]);
			// A neighbour that runs the edge the same way faces the other side.
			if (!shared || mesh.corners[other] == mesh.corners[corner]) { continue; }
			const otherFace = faceOf[other];
			const otherNext =
				other + 1 < mesh.faces[otherFace + 1] ? other + 1 : mesh.faces[otherFace];
			join(roots, corner, otherNext);
			join(roots, next, other);
		}
	}
	let sums: Vec<float64> = new Array(cornerCount * 3);
	let areas: Vec<Real3> = [];
	for (let face = 0; face < mesh.faceCount(); face++) {
		const area = areaOf(mesh, face);
		areas.push(area);
		for (let corner = mesh.faces[face]; corner < mesh.faces[face + 1]; corner++) {
			const at = rootOf(roots, corner) * 3;
			sums[at] += area.x;
			sums[at + 1] += area.y;
			sums[at + 2] += area.z;
		}
	}
	let normals: Vec<float32> = [];
	for (let corner = 0; corner < cornerCount; corner++) {
		const at = rootOf(roots, corner) * 3;
		pushUnit(normals, real3(sums[at], sums[at + 1], sums[at + 2]), areas[faceOf[corner]]);
	}
	return normals;
}

// `v` at unit length; `instead`, else up, for one that has none.
export function pushUnit(ref normals: Vec<float32>, v: Real3, instead: Real3): void {
	let length = lengthOf(v);
	let from = v;
	if (!(length > 0.0) || !Number.isFinite(length)) {
		from = instead;
		length = lengthOf(instead);
	}
	if (!(length > 0.0) || !Number.isFinite(length)) {
		from = real3(0.0, 1.0, 0.0);
		length = 1.0;
	}
	normals.push((from.x / length) as float32);
	normals.push((from.y / length) as float32);
	normals.push((from.z / length) as float32);
}
