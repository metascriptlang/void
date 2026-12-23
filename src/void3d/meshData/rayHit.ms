import { Face } from "../../gpu/state";
import { Vec3, vec3 } from "../../math/math3d";
import { Ray } from "../ray";
import { MeshData, MeshError, Uv } from "./mesh";

export struct MeshRayHit {
	distance: float32;
	uv: Uv | null;
}

// PENDING3D: pick-culling-follows-material
export function rayIntersection(
	this data: Readonly<MeshData>, ray: Ray, culling: Face,
): MeshRayHit {
	return intersectTriangles(data, ray, culling, 0, data.triangleCount());
}

export function rayIntersectionElements(
	this data: Readonly<MeshData>, ray: Ray, culling: Face, base: int32, count: int32,
): Result<MeshRayHit, MeshError> {
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	if (data.indices.length > 0x7fffffff || data.vertices.length > 0x7fffffff ||
		(data.wideIndices !== null && data.wideIndices.length > 0x7fffffff)) {
		return Result.err(MeshError.DrawRange);
	}
	const total: int32 = data.isIndexed() ? data.indexCount() : data.vertexCount();
	if (base < 0 || count < 0 || base % 3 != 0 || count % 3 != 0 ||
		base > total || count > total - base) {
		return Result.err(MeshError.DrawRange);
	}
	return Result.ok(intersectTriangles(data, ray, culling, base / 3, count / 3));
}

function intersectTriangles(
	data: Readonly<MeshData>, ray: Ray, culling: Face, first: int32, count: int32,
): MeshRayHit {
	let best: float32 = -1.0;
	let hitTriangle: int32 = -1;
	let hitU: float32 = 0.0;
	let hitV: float32 = 0.0;
	for (let triangle = first; triangle < first + count; triangle++) {
		const p0: Vec3 = data.cornerOf(triangle, 0);
		const edge1: Vec3 = data.cornerOf(triangle, 1) - p0;
		const edge2: Vec3 = data.cornerOf(triangle, 2) - p0;
		const p: Vec3 = ray.direction.cross(edge2);
		const det: float32 = edge1.dot(p);
		if (!facesKept(det, culling)) { continue; }
		const inverseDet: float32 = 1.0 / det;
		const fromCorner: Vec3 = ray.origin - p0;
		const u: float32 = fromCorner.dot(p) * inverseDet;
		if (u < 0.0 || u > 1.0) { continue; }
		const q: Vec3 = fromCorner.cross(edge1);
		const v: float32 = ray.direction.dot(q) * inverseDet;
		if (v < 0.0 || u + v > 1.0) { continue; }
		const distance: float32 = edge2.dot(q) * inverseDet;
		if (distance < RAY_EPSILON) { continue; }
		if (best < 0.0 || distance < best) {
			best = distance;
			hitTriangle = triangle;
			hitU = u;
			hitV = v;
		}
	}
	return {
		distance: best,
		uv: hitTriangle >= 0 && data.hasUvs ? data.interpolateUv(hitTriangle, hitU, hitV) : null,
	};
}

function interpolateUv(this data: Readonly<MeshData>, triangle: int32, u: float32, v: float32): Uv {
	const at: int32 = triangle * 3;
	const stride: int32 = data.stride();
	const indexed: boolean = data.isIndexed();
	const a: int32 = (indexed ? (data.indexAt(at) as int32) : at) * stride + 6;
	const b: int32 = (indexed ? (data.indexAt(at + 1) as int32) : at + 1) * stride + 6;
	const c: int32 = (indexed ? (data.indexAt(at + 2) as int32) : at + 2) * stride + 6;
	const w: float32 = 1.0 - u - v;
	return {
		u: data.vertices[a] * w + data.vertices[b] * u + data.vertices[c] * v,
		v: data.vertices[a + 1] * w + data.vertices[b + 1] * u + data.vertices[c + 1] * v,
	};
}

// hxd.Math.EPSILON.
const RAY_EPSILON: float32 = 1e-10;

function facesKept(det: float32, culling: Face): boolean {
	return match (culling) {
		Face.Back => det >= RAY_EPSILON,
		Face.Front => det <= -RAY_EPSILON,
		Face.None => det >= RAY_EPSILON || det <= -RAY_EPSILON,
	};
}

function cornerOf(this data: Readonly<MeshData>, triangle: int32, corner: int32): Vec3 {
	const at: int32 = triangle * 3 + corner;
	const vertex: int32 = data.isIndexed() ? (data.indexAt(at) as int32) : at;
	const base: int32 = vertex * data.stride();
	return vec3(data.vertices[base], data.vertices[base + 1], data.vertices[base + 2]);
}
