import {
	Mat4, Vec3, determinant3x3, normalMatrix, transformDirection, vec3,
} from "../../math/math3d";
import { Bounds3D, addPoint } from "../bounds";
import { MAX_MESH_VERTICES, MeshData, MeshError, validVertexStorage } from "./mesh";

const FLOAT32_MAX: float64 = 3.4028234663852886e38;

function coordinateInRange(value: float64): boolean {
	return value >= -FLOAT32_MAX && value <= FLOAT32_MAX;
}

// Gives every triangle corner a vertex of its own and drops the indices, Bevy's
// `Mesh::duplicate_vertices`; `sources` receives the vertex each new one copies.
export function duplicateVertices(
	ref data: MeshData,
	ref sources: Vec<int32>,
): Result<void, MeshError> {
	if (!data.validIndices()) { return Result.err(MeshError.IndexOutOfRange); }
	const width: int32 = data.stride();
	const corners: int32 = data.triangleCount() * 3;
	if (corners > MAX_MESH_VERTICES / width) { return Result.err(MeshError.TooManyVertices); }
	const indexed: boolean = data.isIndexed();
	let vertices: Vec<float32> = [];
	for (let corner = 0; corner < corners; corner++) {
		const vertex: int32 = indexed ? data.indexAt(corner) as int32 : corner;
		sources.push(vertex);
		for (let k = 0; k < width; k++) { vertices.push(data.vertices[vertex * width + k]); }
	}
	data.vertices = move vertices;
	data.indices = [];
	data.wideIndices = null;
	recomputeBounds(data);
	return Result.ok(null);
}

export function recomputeNormals(ref data: MeshData): Result<void, MeshError> {
	const width: int32 = data.stride();
	if (!data.validVertexStorage()) { return Result.err(MeshError.VertexStorage); }
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	if (!data.validIndices()) { return Result.err(MeshError.IndexOutOfRange); }
	for (let at = 0; at < data.vertices.length; at += width) {
		if (!Number.isFinite(data.vertices[at]) || !Number.isFinite(data.vertices[at + 1])
			|| !Number.isFinite(data.vertices[at + 2])) {
			return Result.err(MeshError.PositionRange);
		}
	}
	const count: int32 = data.vertexCount();
	let normals: Vec<float64> = new Array(count * 3);
	const indexed: boolean = data.isIndexed();
	const faces: int32 = data.triangleCount();
	for (let face = 0; face < faces; face++) {
		const corner: int32 = face * 3;
		const a: int32 = indexed ? data.indexAt(corner) as int32 : corner;
		const b: int32 = indexed ? data.indexAt(corner + 1) as int32 : corner + 1;
		const c: int32 = indexed ? data.indexAt(corner + 2) as int32 : corner + 2;
		const at: int32 = a * width;
		const bt: int32 = b * width;
		const ct: int32 = c * width;
		const ux: float64 = (data.vertices[bt] as float64) - (data.vertices[at] as float64);
		const uy: float64 = (data.vertices[bt + 1] as float64) - (data.vertices[at + 1] as float64);
		const uz: float64 = (data.vertices[bt + 2] as float64) - (data.vertices[at + 2] as float64);
		const vx: float64 = (data.vertices[ct] as float64) - (data.vertices[at] as float64);
		const vy: float64 = (data.vertices[ct + 1] as float64) - (data.vertices[at + 1] as float64);
		const vz: float64 = (data.vertices[ct + 2] as float64) - (data.vertices[at + 2] as float64);
		const nx: float64 = uy * vz - uz * vy;
		const ny: float64 = uz * vx - ux * vz;
		const nz: float64 = ux * vy - uy * vx;
		for (let vertex = 0; vertex < 3; vertex++) {
			const normalAt: int32 = (vertex == 0 ? a : (vertex == 1 ? b : c)) * 3;
			normals[normalAt] += nx;
			normals[normalAt + 1] += ny;
			normals[normalAt + 2] += nz;
		}
	}
	for (let vertex = 0; vertex < count; vertex++) {
		const normalAt: int32 = vertex * 3;
		const nx: float64 = normals[normalAt];
		const ny: float64 = normals[normalAt + 1];
		const nz: float64 = normals[normalAt + 2];
		const squared: float64 = nx * nx + ny * ny + nz * nz;
		const inverse: float64 = squared < 1.0e-20 ? 0.0 : 1.0 / Math.sqrt(squared);
		const at: int32 = vertex * width;
		data.vertices[at + 3] = (nx * inverse) as float32;
		data.vertices[at + 4] = (ny * inverse) as float32;
		data.vertices[at + 5] = (nz * inverse) as float32;
	}
	return Result.ok(null);
}

export function translate(ref data: MeshData, offset: Vec3): Result<void, MeshError> {
	const width: int32 = data.stride();
	if (!data.validVertexStorage()) { return Result.err(MeshError.VertexStorage); }
	if (!Number.isFinite(offset.x) || !Number.isFinite(offset.y) || !Number.isFinite(offset.z)) {
		return Result.err(MeshError.TranslationOffset);
	}
	for (let at = 0; at < data.vertices.length; at += width) {
		const x: float64 = (data.vertices[at] as float64) + (offset.x as float64);
		const y: float64 = (data.vertices[at + 1] as float64) + (offset.y as float64);
		const z: float64 = (data.vertices[at + 2] as float64) + (offset.z as float64);
		if (!coordinateInRange(x) || !coordinateInRange(y) || !coordinateInRange(z)) {
			return Result.err(MeshError.PositionRange);
		}
	}
	for (let at = 0; at < data.vertices.length; at += width) {
		data.vertices[at] = ((data.vertices[at] as float64) + (offset.x as float64)) as float32;
		data.vertices[at + 1] =
			((data.vertices[at + 1] as float64) + (offset.y as float64)) as float32;
		data.vertices[at + 2] =
			((data.vertices[at + 2] as float64) + (offset.z as float64)) as float32;
	}
	recomputeBounds(data);
	return Result.ok(null);
}

export function scaleUniform(ref data: MeshData, factor: float32): Result<void, MeshError> {
	const width: int32 = data.stride();
	if (!data.validVertexStorage()) { return Result.err(MeshError.VertexStorage); }
	if (!Number.isFinite(factor)) { return Result.err(MeshError.ScaleParameters); }
	for (let at = 0; at < data.vertices.length; at += width) {
		const x: float64 = (data.vertices[at] as float64) * (factor as float64);
		const y: float64 = (data.vertices[at + 1] as float64) * (factor as float64);
		const z: float64 = (data.vertices[at + 2] as float64) * (factor as float64);
		if (!coordinateInRange(x) || !coordinateInRange(y) || !coordinateInRange(z)) {
			return Result.err(MeshError.PositionRange);
		}
	}
	for (let at = 0; at < data.vertices.length; at += width) {
		data.vertices[at] = ((data.vertices[at] as float64) * (factor as float64)) as float32;
		data.vertices[at + 1] =
			((data.vertices[at + 1] as float64) * (factor as float64)) as float32;
		data.vertices[at + 2] =
			((data.vertices[at + 2] as float64) * (factor as float64)) as float32;
	}
	recomputeBounds(data);
	return Result.ok(null);
}

export function scaleUvs(ref data: MeshData, su: float32, sv: float32): Result<void, MeshError> {
	if (!data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	const width: int32 = data.stride();
	if (!data.validVertexStorage()) { return Result.err(MeshError.VertexStorage); }
	if (!Number.isFinite(su) || !Number.isFinite(sv)) {
		return Result.err(MeshError.UvScaleParameters);
	}
	for (let at = 0; at < data.vertices.length; at += width) {
		const u: float64 = (data.vertices[at + 6] as float64) * (su as float64);
		const v: float64 = (data.vertices[at + 7] as float64) * (sv as float64);
		if (!coordinateInRange(u) || !coordinateInRange(v)) {
			return Result.err(MeshError.UvRange);
		}
	}
	for (let at = 0; at < data.vertices.length; at += width) {
		data.vertices[at + 6] = ((data.vertices[at + 6] as float64) * (su as float64)) as float32;
		data.vertices[at + 7] = ((data.vertices[at + 7] as float64) * (sv as float64)) as float32;
	}
	return Result.ok(null);
}

// h3d.prim.Quads.transform over every vertex: positions as points, normals through the normal
// matrix, tangents as directions. A mirroring matrix keeps front faces outward by reversing each
// triangle and the bitangent sign.
// PENDING3D: transform-normal-matrix
export function transform(ref data: MeshData, matrix: Mat4): Result<void, MeshError> {
	const width: int32 = data.stride();
	if (!data.validVertexStorage()) { return Result.err(MeshError.VertexStorage); }
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	const determinant: float32 = matrix.determinant3x3();
	if (!Number.isFinite(determinant) || determinant == 0.0 || matrix.m14 != 0.0
		|| matrix.m24 != 0.0 || matrix.m34 != 0.0 || matrix.m44 != 1.0
		|| !Number.isFinite(matrix.m41) || !Number.isFinite(matrix.m42)
		|| !Number.isFinite(matrix.m43)) {
		return Result.err(MeshError.TransformParameters);
	}
	const normals: Mat4 = matrix.normalMatrix();
	const mirrored: boolean = determinant < 0.0;
	let vertices: Vec<float32> = [...data.vertices];
	for (let at = 0; at < vertices.length; at += width) {
		const point: Vec3 = vec3(vertices[at], vertices[at + 1], vertices[at + 2]) * matrix;
		if (!Number.isFinite(point.x) || !Number.isFinite(point.y)
			|| !Number.isFinite(point.z)) {
			return Result.err(MeshError.PositionRange);
		}
		const normal: Vec3 = vec3(vertices[at + 3], vertices[at + 4], vertices[at + 5])
			.transformDirection(normals).normalized();
		vertices[at] = point.x;
		vertices[at + 1] = point.y;
		vertices[at + 2] = point.z;
		vertices[at + 3] = normal.x;
		vertices[at + 4] = normal.y;
		vertices[at + 5] = normal.z;
		if (data.hasTangents) {
			const tangent: Vec3 = vec3(vertices[at + 12], vertices[at + 13], vertices[at + 14])
				.transformDirection(matrix).normalized();
			vertices[at + 12] = tangent.x;
			vertices[at + 13] = tangent.y;
			vertices[at + 14] = tangent.z;
			if (mirrored) { vertices[at + 15] = -vertices[at + 15]; }
		}
	}
	data.vertices = move vertices;
	if (mirrored) { reverseWinding(data); }
	recomputeBounds(data);
	return Result.ok(null);
}

function reverseWinding(ref data: MeshData): void {
	if (data.isIndexed()) {
		for (let corner = 0; corner + 2 < data.indexCount(); corner += 3) {
			if (data.wideIndices !== null) {
				const second: uint32 = data.wideIndices[corner + 1];
				data.wideIndices[corner + 1] = data.wideIndices[corner + 2];
				data.wideIndices[corner + 2] = second;
			} else {
				const second: uint16 = data.indices[corner + 1];
				data.indices[corner + 1] = data.indices[corner + 2];
				data.indices[corner + 2] = second;
			}
		}
		return;
	}
	const width: int32 = data.stride();
	for (let triangle = 0; triangle < data.triangleCount(); triangle++) {
		const second: int32 = (triangle * 3 + 1) * width;
		const third: int32 = second + width;
		for (let k = 0; k < width; k++) {
			const value: float32 = data.vertices[second + k];
			data.vertices[second + k] = data.vertices[third + k];
			data.vertices[third + k] = value;
		}
	}
}

// Recomputes the bounds from the vertices, h3d.prim.Polygon.getBounds. The builders keep the
// bounds current, so this is for a caller that edited `vertices` itself — a vertex-baked
// animation frame (M9) swapping positions under a mesh that keeps its indices.
export function recomputeBounds(ref data: MeshData): void {
	let box: Bounds3D = Bounds3D.empty();
	const count: int32 = data.vertexCount();
	for (let i = 0; i < count; i++) {
		const base: int32 = i * data.stride();
		addPoint(box, vec3(data.vertices[base], data.vertices[base + 1], data.vertices[base + 2]));
	}
	data.bounds = box;
}
