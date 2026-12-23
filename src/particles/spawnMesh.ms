// A mesh as the patches a spawn draws from (surfaceBlock.ms), by the shape's meshShapeType: every
// vertex alike, or a triangle by its area and then one of its edges or a point on it, as Unity's
// captures show (tests/unity/goldens shape_mesh_*).

import { Vec3, cross, length } from "../math/math3d";
import { MeshShapeType } from "./asset";
import { PATCH_ROWS } from "./surfaceBlock";
import { Vec4f, vec4f } from "../shader/std";

export enum SpawnMeshError {
	NoVertices,
	// One normal per vertex.
	NormalCount,
	// Three indices a triangle, each of a vertex.
	Triangles,
	NonFinite,
}

struct Weighted {
	rows: Vec<Vec4f>;
	weights: Vec<float32>;
}

function between(a: Vec3, b: Vec3, w: float32): Vec4f {
	return vec4f(b.x - a.x, b.y - a.y, b.z - a.z, w);
}

function addPatch(
	ref out: Weighted, positions: Readonly<Span<Vec3>>, normals: Readonly<Span<Vec3>>, a: int32,
	b: int32, c: int32, triangle: boolean, weight: float32,
): void {
	const p: Vec3 = positions[a];
	const n: Vec3 = normals[a];
	out.rows.push(vec4f(p.x, p.y, p.z, 1.0));
	out.rows.push(between(p, positions[b], 0.0));
	out.rows.push(between(p, positions[c], triangle ? 1.0 : 0.0));
	out.rows.push(vec4f(n.x, n.y, n.z, 0.0));
	out.rows.push(between(n, normals[b], 0.0));
	out.rows.push(between(n, normals[c], 0.0));
	out.weights.push(weight);
}

// Vose's alias table over `weights`, in the w of each patch's first two rows.
function alias(ref out: Weighted): void {
	const count: int32 = out.weights.length as int32;
	let total: float64 = 0.0;
	for (const w of out.weights) { total += w as float64; }
	let left: Vec<float64> = [];
	let small: Vec<int32> = [];
	let large: Vec<int32> = [];
	for (let k = 0; k < count; k++) {
		const share: float64 = total > 0.0
			? (out.weights[k] as float64) * (count as float64) / total : 1.0;
		left.push(share);
		if (share < 1.0) { small.push(k); } else { large.push(k); }
	}
	while (small.length > 0 && large.length > 0) {
		const less: int32 = small.pop() as int32;
		const more: int32 = large.pop() as int32;
		out.rows[less * PATCH_ROWS].w = left[less] as float32;
		out.rows[less * PATCH_ROWS + 1].w = more as float32;
		left[more] = left[more] + left[less] - 1.0;
		if (left[more] < 1.0) { small.push(more); } else { large.push(more); }
	}
}

export function spawnPatches(
	by: MeshShapeType, positions: Readonly<Span<Vec3>>, normals: Readonly<Span<Vec3>>,
	indices: Readonly<Span<int32>>,
): Result<Vec<Vec4f>, SpawnMeshError> {
	const vertices: int32 = positions.length as int32;
	if (vertices == 0) { return Result.err(SpawnMeshError.NoVertices); }
	if ((normals.length as int32) != vertices) { return Result.err(SpawnMeshError.NormalCount); }
	for (let i = 0; i < vertices; i++) {
		const sum: float32 = positions[i].x + positions[i].y + positions[i].z + normals[i].x +
			normals[i].y + normals[i].z;
		if (!Number.isFinite(sum)) { return Result.err(SpawnMeshError.NonFinite); }
	}
	let out: Weighted = { rows: [], weights: [] };
	if (by == MeshShapeType.Vertex) {
		for (let i = 0; i < vertices; i++) {
			addPatch(out, positions, normals, i, i, i, false, 1.0);
		}
		return Result.ok(out.rows);
	}
	if (indices.length == 0 || indices.length % 3 != 0) {
		return Result.err(SpawnMeshError.Triangles);
	}
	for (const i of indices) {
		if (i < 0 || i >= vertices) { return Result.err(SpawnMeshError.Triangles); }
	}
	for (let t = 0; t < indices.length; t += 3) {
		const a: int32 = indices[t];
		const b: int32 = indices[t + 1];
		const c: int32 = indices[t + 2];
		const area: float32 =
			(positions[b] - positions[a]).cross(positions[c] - positions[a]).length();
		if (by == MeshShapeType.Triangle) {
			addPatch(out, positions, normals, a, b, c, true, area);
			continue;
		}
		addPatch(out, positions, normals, a, b, a, false, area);
		addPatch(out, positions, normals, b, c, b, false, area);
		addPatch(out, positions, normals, c, a, c, false, area);
	}
	alias(out);
	return Result.ok(out.rows);
}
