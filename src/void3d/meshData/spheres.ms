import { Vec3, vec3 } from "../../math/math3d";
import { cosf, sinf } from "../../math/scalar";
import { addTexturedVertex, addTriangle, addVertex, checkIndexedAppend } from "./append";
import { MAX_MESH_VERTICES, MeshData, MeshError, Rgba } from "./mesh";

export function addSphere(
	ref data: MeshData,
	radius: float32,
	color: Rgba,
	sectors: int32,
	stacks: int32,
	portion: float32 = 1.0,
): Result<int32, MeshError> {
	const _appendable = try data.checkIndexedAppend();
	if (radius <= 0.0 || !Number.isFinite(radius) || sectors < 3 || stacks < 2
		|| !(portion > 0.0 && portion <= 1.0)) {
		return Result.err(MeshError.SphereParameters);
	}
	const closed: boolean = portion == 1.0;
	const vertices: int64 = ((sectors as int64) + 1) * ((stacks as int64) + 1);
	if (vertices > (MAX_MESH_VERTICES as int64) || !data.hasRoomFor(vertices as int32)) {
		return Result.err(MeshError.TooManyVertices);
	}
	const corners: int64 = closed ? (sectors as int64) * ((stacks as int64) - 1) * 6
		: (sectors as int64) * ((stacks as int64) * 2 - 1) * 3;
	if (corners > (0x7fffffff as int64) - (data.indexCount() as int64)) {
		return Result.err(MeshError.DrawRange);
	}
	const first: int32 = data.vertexCount();
	const pi: float32 = 3.141592653589793;
	for (let y = 0; y <= stacks; y++) {
		const latitude: float32 = pi * portion * (y as float32) / (stacks as float32);
		const bottomPole: boolean = closed && y == stacks;
		const radial: float32 = y == 0 || bottomPole ? 0.0 : sinf(latitude);
		const vertical: float32 = y == 0 ? 1.0 : (bottomPole ? -1.0 : cosf(latitude));
		for (let x = 0; x <= sectors; x++) {
			const longitude: float32 = x == sectors ? 0.0
				: 2.0 * pi * (x as float32) / (sectors as float32);
			const normal: Vec3 = vec3(radial * cosf(longitude), vertical, radial * sinf(longitude));
			const added = data.hasUvs ? addTexturedVertex(data, normal.scaled(radius), normal,
				{ u: 1.0 - (x as float32) / (sectors as float32),
					v: (y as float32) / (stacks as float32) }, color)
				: addVertex(data, normal.scaled(radius), normal, color);
			if (!added.ok) { return Result.err(added.error); }
		}
	}
	for (let y = 0; y < stacks; y++) {
		for (let x = 0; x < sectors; x++) {
			const v2: int32 = first + x + y * (sectors + 1);
			const v1: int32 = v2 + 1;
			const v3: int32 = v2 + sectors + 1;
			const v4: int32 = v3 + 1;
			if (y != 0) { const _top = try addTriangle(data, v1, v4, v2); }
			if (y != stacks - 1 || !closed) {
				const _bottom = try addTriangle(data, v2, v4, v3);
			}
		}
	}
	return Result.ok(first);
}

export function addGeoSphere(
	ref data: MeshData,
	radius: float32,
	color: Rgba,
	subdivisions: int32,
): Result<int32, MeshError> {
	if (data.hasSkin) { return Result.err(MeshError.SkinAdded); }
	if (data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	if (data.hasTangents) { return Result.err(MeshError.TangentsAdded); }
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	if (data.vertexCount() > 0 && !data.isIndexed()) {
		return Result.err(MeshError.UnindexedAppend);
	}
	if (radius <= 0.0 || !Number.isFinite(radius) || subdivisions < 0) {
		return Result.err(MeshError.GeoSphereParameters);
	}
	let plannedVertices: int64 = 6;
	let plannedTriangles: int64 = 8;
	for (let level = 0; level <= subdivisions; level++) {
		if (plannedVertices > (MAX_MESH_VERTICES as int64)
			|| !data.hasRoomFor(plannedVertices as int32)) {
			return Result.err(MeshError.TooManyVertices);
		}
		if (plannedTriangles * 3 > (0x7fffffff as int64) - (data.indexCount() as int64)) {
			return Result.err(MeshError.DrawRange);
		}
		if (level != subdivisions) {
			plannedVertices += plannedTriangles * 3;
			plannedTriangles *= 4;
		}
	}
	const diagonal: float32 = 0.7071067811865476;
	let points: Vec<Vec3> = [
		vec3(0.0, 1.0, 0.0), vec3(0.0, -1.0, 0.0),
		vec3(-diagonal, 0.0, -diagonal), vec3(diagonal, 0.0, -diagonal),
		vec3(diagonal, 0.0, diagonal), vec3(-diagonal, 0.0, diagonal),
	];
	let faces: Vec<int32> = [
		0, 3, 4, 0, 4, 5, 0, 5, 2, 0, 2, 3,
		1, 4, 3, 1, 5, 4, 1, 2, 5, 1, 3, 2,
	];
	for (let level = 0; level < subdivisions; level++) {
		let next: Vec<int32> = [];
		for (let i = 0; i < faces.length; i += 3) {
			const a: int32 = faces[i];
			const b: int32 = faces[i + 1];
			const c: int32 = faces[i + 2];
			const start: int32 = points.length as int32;
			points.push((points[a] + points[b]).normalized());
			points.push((points[b] + points[c]).normalized());
			points.push((points[c] + points[a]).normalized());
			next.push(start);
			next.push(start + 1);
			next.push(start + 2);
			next.push(a);
			next.push(start);
			next.push(start + 2);
			next.push(start);
			next.push(b);
			next.push(start + 1);
			next.push(start + 1);
			next.push(c);
			next.push(start + 2);
		}
		faces = move next;
	}
	let normals: Vec<Vec3> = [];
	for (let i = 0; i < points.length; i++) { normals.push(vec3(0.0, 0.0, 0.0)); }
	for (let i = 0; i < faces.length; i += 3) {
		const a: int32 = faces[i];
		const b: int32 = faces[i + 2];
		const c: int32 = faces[i + 1];
		const normal: Vec3 = (points[b] - points[a]).cross(points[c] - points[a]);
		normals[a] = normals[a] + normal;
		normals[b] = normals[b] + normal;
		normals[c] = normals[c] + normal;
	}
	const first: int32 = data.vertexCount();
	for (let i = 0; i < points.length; i++) {
		const _vertex = try addVertex(data,
			points[i].scaled(radius), normals[i].normalized(), color);
	}
	for (let i = 0; i < faces.length; i += 3) {
		const _triangle = try addTriangle(data,
			first + faces[i], first + faces[i + 2], first + faces[i + 1]);
	}
	return Result.ok(first);
}
