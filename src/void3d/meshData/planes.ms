import { Vec3, vec3 } from "../../math/math3d";
import { cosf, sinf } from "../../math/scalar";
import {
	addQuad, addTexturedVertex, addTriangle, addVertex, checkIndexedAppend,
} from "./append";
import { MAX_MESH_VERTICES, MeshData, MeshError, Rgba } from "./mesh";

// One quad in the XZ plane at y = 0, facing up: h3d.prim.Plane2D turned into the ground plane
// this renderer's Y-up world wants. `halfSize` is half its edge, so the plane spans
// [-halfSize, halfSize] on both axes.
export function addPlane(
	ref data: MeshData,
	halfSize: float32,
	color: Rgba,
): Result<int32, MeshError> {
	return addQuad(
		data,
		vec3(-halfSize, 0.0, -halfSize),
		vec3(-halfSize, 0.0, halfSize),
		vec3(halfSize, 0.0, halfSize),
		vec3(halfSize, 0.0, -halfSize),
		vec3(0.0, 1.0, 0.0),
		color,
	);
}

export function addGrid(
	ref data: MeshData,
	columns: int32,
	rows: int32,
	cellWidth: float32,
	cellDepth: float32,
	color: Rgba,
): Result<int32, MeshError> {
	const _appendable = try data.checkIndexedAppend();
	const extentX: float32 = cellWidth * (columns as float32);
	const extentZ: float32 = cellDepth * (rows as float32);
	if (columns < 1 || rows < 1 || cellWidth <= 0.0 || cellDepth <= 0.0
		|| !Number.isFinite(extentX) || !Number.isFinite(extentZ)) {
		return Result.err(MeshError.GridParameters);
	}
	const vertices: int64 = ((columns as int64) + 1) * ((rows as int64) + 1);
	if (vertices > (MAX_MESH_VERTICES as int64) || !data.hasRoomFor(vertices as int32)) {
		return Result.err(MeshError.TooManyVertices);
	}
	if ((columns as int64) * (rows as int64) * 6
		> (0x7fffffff as int64) - (data.indexCount() as int64)) {
		return Result.err(MeshError.DrawRange);
	}
	const first: int32 = data.vertexCount();
	const normal: Vec3 = vec3(0.0, 1.0, 0.0);
	for (let y = 0; y <= rows; y++) {
		for (let x = 0; x <= columns; x++) {
			const point: Vec3 = vec3((x as float32) * cellWidth, 0.0, (y as float32) * cellDepth);
			const added = data.hasUvs ? addTexturedVertex(data, point, normal,
				{ u: (x as float32) / (columns as float32),
					v: (y as float32) / (rows as float32) }, color)
				: addVertex(data, point, normal, color);
			if (!added.ok) { return Result.err(added.error); }
		}
	}
	for (let y = 0; y < rows; y++) {
		for (let x = 0; x < columns; x++) {
			const a: int32 = first + x + y * (columns + 1);
			const b: int32 = a + 1;
			const c: int32 = a + columns + 1;
			const _first = try addTriangle(data, a, c, b);
			const _second = try addTriangle(data, b, c, c + 1);
		}
	}
	return Result.ok(first);
}

const FULL_TURN: float32 = 6.283185307179586;

// PENDING3D: disc-sector-ends-at-angle
export function addDisc(
	ref data: MeshData,
	radius: float32,
	color: Rgba,
	segments: int32,
	thetaStart: float32 = 0.0,
	thetaLength: float32 = FULL_TURN,
): Result<int32, MeshError> {
	const _appendable = try data.checkIndexedAppend();
	if (radius <= 0.0 || !Number.isFinite(radius) || segments < 3
		|| !Number.isFinite(thetaStart) || !(thetaLength > 0.0 && thetaLength <= FULL_TURN)) {
		return Result.err(MeshError.DiscParameters);
	}
	const closed: boolean = thetaLength == FULL_TURN;
	const rim: int32 = closed ? segments : segments + 1;
	const vertices: int64 = (rim as int64) + 1;
	if (vertices > (MAX_MESH_VERTICES as int64) || !data.hasRoomFor(vertices as int32)) {
		return Result.err(MeshError.TooManyVertices);
	}
	if ((segments as int64) * 3 > (0x7fffffff as int64) - (data.indexCount() as int64)) {
		return Result.err(MeshError.DrawRange);
	}
	const first: int32 = data.vertexCount();
	const normal: Vec3 = vec3(0.0, 1.0, 0.0);
	for (let i = 0; i <= rim; i++) {
		const angle: float32 = thetaStart + thetaLength * (i as float32) / (segments as float32);
		const point: Vec3 = i == rim ? vec3(0.0, 0.0, 0.0)
			: vec3(radius * cosf(angle), 0.0, radius * sinf(angle));
		const added = data.hasUvs ? addTexturedVertex(data, point, normal,
			{ u: (point.x / radius + 1.0) * 0.5, v: (point.z / radius + 1.0) * 0.5 }, color)
			: addVertex(data, point, normal, color);
		if (!added.ok) { return Result.err(added.error); }
	}
	for (let i = 0; i < segments; i++) {
		const _triangle = try addTriangle(data, first + i, first + rim,
			first + (i + 1) % rim);
	}
	return Result.ok(first);
}
