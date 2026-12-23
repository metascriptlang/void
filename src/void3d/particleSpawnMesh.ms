// A particle system's ShapeType.Mesh over the geometry void3d already holds.

import { Vec3, vec3 } from "../math/math3d";
import { SpawnMeshError } from "../particles/spawnMesh";
import { ParticleSystem, placeSpawnMesh } from "../particles/system";
import { MeshData, indexAt, isIndexed, indexCount, stride, vertexCount } from "./meshData";

// placeSpawnMesh over `data`, whose vertices start with a position and a normal; one without
// indices is a triangle per three vertices.
export function placeSpawnMeshData(
	ref sys: ParticleSystem, data: Readonly<MeshData>,
): Result<int32, SpawnMeshError> {
	const vertices: int32 = data.vertexCount();
	const step: int32 = data.stride();
	let positions: Vec<Vec3> = [];
	let normals: Vec<Vec3> = [];
	for (let i = 0; i < vertices; i++) {
		const at: int32 = i * step;
		positions.push(vec3(data.vertices[at], data.vertices[at + 1], data.vertices[at + 2]));
		normals.push(vec3(data.vertices[at + 3], data.vertices[at + 4], data.vertices[at + 5]));
	}
	let indices: Vec<int32> = [];
	const indexed: boolean = data.isIndexed();
	const count: int32 = indexed ? data.indexCount() : vertices;
	for (let i = 0; i < count; i++) { indices.push(indexed ? data.indexAt(i) as int32 : i); }
	return placeSpawnMesh(sys, positions, normals, indices);
}
