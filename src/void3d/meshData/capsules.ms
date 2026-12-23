import { Vec3, vec3 } from "../../math/math3d";
import { PI, cosf, sinf } from "../../math/scalar";
import { addTriangle, addVertex, checkColoredAppend, checkRoom } from "./append";
import { MAX_MESH_VERTICES, MeshData, MeshError, Rgba } from "./mesh";
import { addStackFaces } from "./spheres";

export function addCapsuleX(
	ref data: MeshData,
	radius: float32,
	length: float32,
	color: Rgba,
	segments: int32,
): Result<int32, MeshError> {
	return addCapsule(data, radius, length, color, segments, CapsuleAxis.X);
}

export function addCapsuleY(
	ref data: MeshData,
	radius: float32,
	length: float32,
	color: Rgba,
	segments: int32,
): Result<int32, MeshError> {
	return addCapsule(data, radius, length, color, segments, CapsuleAxis.Y);
}

export function addCapsuleZ(
	ref data: MeshData,
	radius: float32,
	length: float32,
	color: Rgba,
	segments: int32,
): Result<int32, MeshError> {
	return addCapsule(data, radius, length, color, segments, CapsuleAxis.Z);
}

enum CapsuleAxis {
	X,
	Y,
	Z,
}

function fromVertical(this axis: CapsuleAxis, v: Vec3): Vec3 {
	return match (axis) {
		CapsuleAxis.X => vec3(-v.y, v.x, v.z),
		CapsuleAxis.Y => v,
		CapsuleAxis.Z => vec3(-v.z, v.x, -v.y),
	};
}

function addCapsule(
	ref data: MeshData,
	radius: float32,
	length: float32,
	color: Rgba,
	segments: int32,
	axis: CapsuleAxis,
): Result<int32, MeshError> {
	const _appendable = try data.checkColoredAppend();
	const extent: float32 = radius + length * 0.5;
	if (radius <= 0.0 || !Number.isFinite(radius) || length < 0.0 || !Number.isFinite(length)
		|| !Number.isFinite(extent) || segments < 3) {
		return Result.err(MeshError.CapsuleParameters);
	}
	const ring: int64 = (segments as int64) + 1;
	const square: int64 = ring * ring;
	if (square > (MAX_MESH_VERTICES as int64) / 2) {
		return Result.err(MeshError.TooManyVertices);
	}
	const vertices: int64 = 2 * square + (segments as int64) * 4 + 2;
	const _room = try data.checkRoom(vertices, (segments as int64) * (segments as int64) * 12);
	const first: int32 = data.vertexCount();
	const _top = try addCapsuleEnd(data, radius, length * 0.5, color, segments, axis, true);
	const _bottom = try addCapsuleEnd(data, radius, length * 0.5, color, segments, axis, false);
	const _side = try addCapsuleSide(data, radius, length * 0.5, color, segments, axis);
	return Result.ok(first);
}

function addCapsuleEnd(
	ref data: MeshData,
	radius: float32,
	halfLength: float32,
	color: Rgba,
	segments: int32,
	axis: CapsuleAxis,
	top: boolean,
): Result<void, MeshError> {
	const offset: float32 = top ? halfLength : -halfLength;
	const phase: float32 = top ? PI * 0.5 : -PI * 0.5;
	const base: int32 = data.vertexCount();
	for (let y = 0; y <= segments; y++) {
		const latitude: float32 = PI * (y as float32) / (segments as float32);
		const radial: float32 = y == 0 || y == segments ? 0.0 : sinf(latitude);
		const vertical: float32 = y == 0 ? 1.0 : (y == segments ? -1.0 : cosf(latitude));
		for (let x = 0; x <= segments; x++) {
			const longitude: float32 = phase + PI * (x as float32) / (segments as float32);
			const edge: boolean = x == 0 || x == segments;
			const c: float32 = edge ? 0.0 : cosf(longitude);
			const s: float32 = edge ? ((x == 0) == top ? 1.0 : -1.0) : sinf(longitude);
			const normal: Vec3 = vec3(vertical, -radial * c, radial * s);
			const _vertex = try addVertex(data,
				axis.fromVertical(normal.scaled(radius) + vec3(0.0, offset, 0.0)),
				axis.fromVertical(normal), color);
		}
	}
	return addStackFaces(data, base, segments, segments, true);
}

function addCapsuleSide(
	ref data: MeshData,
	radius: float32,
	halfLength: float32,
	color: Rgba,
	segments: int32,
	axis: CapsuleAxis,
): Result<void, MeshError> {
	const base: int32 = data.vertexCount();
	for (let y = 0; y <= segments * 2; y++) {
		const angle: float32 = y == segments * 2 ? 0.0
			: PI * (y as float32) / (segments as float32);
		const normal: Vec3 = vec3(cosf(angle), 0.0, sinf(angle));
		const turned: Vec3 = axis.fromVertical(normal);
		const _high = try addVertex(data,
			axis.fromVertical(vec3(normal.x * radius, halfLength, normal.z * radius)),
			turned, color);
		const _low = try addVertex(data,
			axis.fromVertical(vec3(normal.x * radius, -halfLength, normal.z * radius)),
			turned, color);
	}
	for (let y = 0; y < segments * 2; y++) {
		const v0: int32 = base + y * 2;
		const _first = try addTriangle(data, v0, v0 + 2, v0 + 1);
		const _second = try addTriangle(data, v0 + 1, v0 + 2, v0 + 3);
	}
	return Result.ok(null);
}
