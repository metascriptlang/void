// A mesh of fewer triangles, for a level of detail.

import { Vec3, vec3 } from "../math/math3d";
import { floatBits } from "../void2d/floatBits";
import { Bounds3D } from "./bounds";
import { finiteVec } from "./colliderMath";
import {
	MeshData, MeshError, isIndexed, recomputeBounds, stride, triangleCount, validIndices,
} from "./meshData";
import { cornerVertex, validVertexStorage } from "./meshData/mesh";
import { simplifiedIndices } from "./meshopt/simplify";
import { VertexRows } from "./modelMesh/vertexRows";

export struct SimplifyLimits {
	// The share of the triangles that is to stay, 0 to 1.
	keep: float32;
	// How far the surface may move, as a share of the mesh's largest side.
	maxError: float32;
}

// The vertices left are the mesh's own, with all they carry. The border of an open mesh stays, so
// parts that meet at one still do, and a mesh of single quads stays whole.
export function simplified(
	this data: Readonly<MeshData>, limits: SimplifyLimits,
): Result<MeshData, MeshError> {
	if (!(limits.keep >= 0.0 && limits.keep <= 1.0) || !(limits.maxError >= 0.0)) {
		return Result.err(MeshError.SimplifyParameters);
	}
	if (!data.validVertexStorage()) { return Result.err(MeshError.VertexStorage); }
	if (!data.validIndices()) { return Result.err(MeshError.IndexOutOfRange); }
	const width: int32 = data.stride();
	const corners: int32 = data.triangleCount() * 3;
	const indexed: boolean = data.isIndexed();
	const rows = new VertexRows(width);
	let positions: Vec<Vec3> = [];
	let sources: Vec<int32> = [];
	let indices: Vec<int32> = [];
	let row: Vec<uint32> = new Array(width);
	for (let corner = 0; corner < corners; corner++) {
		const vertex: int32 = data.cornerVertex(corner, indexed);
		const at: int32 = vertex * width;
		for (let k = 0; k < width; k++) { row[k] = floatBits(data.vertices[at + k]); }
		const welded: int32 = rows.indexOf(row);
		if (welded == sources.length) {
			const p: Vec3 = vec3(data.vertices[at], data.vertices[at + 1], data.vertices[at + 2]);
			if (!finiteVec(p)) { return Result.err(MeshError.PositionRange); }
			positions.push(p);
			sources.push(vertex);
		}
		indices.push(welded);
	}
	const target: int32 = (((corners / 3) as float32) * limits.keep) as int32 * 3;
	const left: Vec<int32> = simplifiedIndices(indices, positions, target, limits.maxError);
	let made: MeshData = {
		vertices: [], indices: [], wideIndices: null, bounds: Bounds3D.empty(), hasUvs: data.hasUvs,
		hasTangents: data.hasTangents, hasUvB: data.hasUvB, hasSkin: data.hasSkin,
	};
	let places: Vec<int32> = new Array(sources.length as int32);
	let used: int32 = 0;
	let wide: Vec<uint32> = [];
	for (const index of left) {
		if (places[index] == 0) {
			used++;
			places[index] = used;
			const at: int32 = sources[index] * width;
			for (let k = 0; k < width; k++) { made.vertices.push(data.vertices[at + k]); }
		}
		wide.push((places[index] - 1) as uint32);
	}
	if (used > 65535) { made.wideIndices = move wide; }
	else { for (const index of wide) { made.indices.push(index as uint16); } }
	recomputeBounds(made);
	return Result.ok(move made);
}
