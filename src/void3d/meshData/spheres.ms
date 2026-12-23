import { Vec3, vec3 } from "../../math/math3d";
import { PI, cosf, sinf } from "../../math/scalar";
import {
	addShapeVertex, addTriangle, addVertex, checkColoredAppend, checkIndexedAppend, checkRoom,
} from "./append";
import { MeshData, MeshError, Rgba, Uv } from "./mesh";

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
	const corners: int64 = closed ? (sectors as int64) * ((stacks as int64) - 1) * 6
		: (sectors as int64) * ((stacks as int64) * 2 - 1) * 3;
	const _room = try data.checkRoom(vertices, corners);
	const first: int32 = data.vertexCount();
	for (let y = 0; y <= stacks; y++) {
		const latitude: float32 = PI * portion * (y as float32) / (stacks as float32);
		const bottomPole: boolean = closed && y == stacks;
		const radial: float32 = y == 0 || bottomPole ? 0.0 : sinf(latitude);
		const vertical: float32 = y == 0 ? 1.0 : (bottomPole ? -1.0 : cosf(latitude));
		for (let x = 0; x <= sectors; x++) {
			const longitude: float32 = x == sectors ? 0.0
				: 2.0 * PI * (x as float32) / (sectors as float32);
			const normal: Vec3 = vec3(radial * cosf(longitude), vertical, radial * sinf(longitude));
			const uv: Uv = {
				u: 1.0 - (x as float32) / (sectors as float32),
				v: (y as float32) / (stacks as float32),
			};
			const _vertex = try addShapeVertex(data, normal.scaled(radius), normal, uv, color);
		}
	}
	const _faces = try addStackFaces(data, first, sectors, stacks, closed);
	return Result.ok(first);
}

export function addStackFaces(
	ref data: MeshData,
	first: int32,
	sectors: int32,
	stacks: int32,
	closed: boolean,
): Result<void, MeshError> {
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
	return Result.ok(null);
}

export function addGeoSphere(
	ref data: MeshData,
	radius: float32,
	color: Rgba,
	subdivisions: int32,
): Result<int32, MeshError> {
	const _appendable = try data.checkColoredAppend();
	if (radius <= 0.0 || !Number.isFinite(radius) || subdivisions < 0) {
		return Result.err(MeshError.GeoSphereParameters);
	}
	const _room = try data.checkGeoSphereRoom(subdivisions);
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
	for (let level = 0; level < subdivisions; level++) { faces = subdivided(points, faces); }
	const normals: Vec<Vec3> = summedNormals(points, faces);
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

function checkGeoSphereRoom(
	this data: Readonly<MeshData>,
	subdivisions: int32,
): Result<void, MeshError> {
	let vertices: int64 = 6;
	let triangles: int64 = 8;
	const _octahedron = try data.checkRoom(vertices, triangles * 3);
	for (let level = 0; level < subdivisions; level++) {
		vertices += triangles * 3;
		triangles *= 4;
		const _level = try data.checkRoom(vertices, triangles * 3);
	}
	return Result.ok(null);
}

function pushFace(ref faces: Vec<int32>, a: int32, b: int32, c: int32): void {
	faces.push(a);
	faces.push(b);
	faces.push(c);
}

function subdivided(ref points: Vec<Vec3>, faces: Readonly<Span<int32>>): Vec<int32> {
	let next: Vec<int32> = [];
	for (let i = 0; i < faces.length; i += 3) {
		const a: int32 = faces[i];
		const b: int32 = faces[i + 1];
		const c: int32 = faces[i + 2];
		const start: int32 = points.length as int32;
		points.push((points[a] + points[b]).normalized());
		points.push((points[b] + points[c]).normalized());
		points.push((points[c] + points[a]).normalized());
		pushFace(next, start, start + 1, start + 2);
		pushFace(next, a, start, start + 2);
		pushFace(next, start, b, start + 1);
		pushFace(next, start + 1, c, start + 2);
	}
	return next;
}

function summedNormals(points: Readonly<Span<Vec3>>, faces: Readonly<Span<int32>>): Vec<Vec3> {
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
	return normals;
}
