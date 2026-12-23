import { Vec3, vec3 } from "../../math/math3d";
import { TAU, cosf, sinf } from "../../math/scalar";
import { addShapeVertex, addTriangle, checkIndexedAppend, checkRoom } from "./append";
import { MeshData, MeshError, Rgba, Uv } from "./mesh";

// three.js CylinderGeometry's torso (r186 9b4a2ac), centred on the origin: rows from the top
// (radiusTop) to the bottom (radiusBottom), normals tilted by the slope, so radiusTop 0 is a cone.
// A ring of radius 0 draws no triangle there, as three.js skips them. Caps are addDisc.
export function addCylinderTorso(
	ref data: MeshData,
	radiusTop: float32,
	radiusBottom: float32,
	height: float32,
	color: Rgba,
	radialSegments: int32,
	heightSegments: int32,
): Result<int32, MeshError> {
	const _appendable = try data.checkIndexedAppend();
	if (radiusTop < 0.0 || !Number.isFinite(radiusTop) || radiusBottom < 0.0
		|| !Number.isFinite(radiusBottom) || radiusTop + radiusBottom <= 0.0
		|| height <= 0.0 || !Number.isFinite(height) || radialSegments < 3 || heightSegments < 1) {
		return Result.err(MeshError.CylinderParameters);
	}
	const vertices: int64 = ((radialSegments as int64) + 1) * ((heightSegments as int64) + 1);
	const corners: int64 = (radialSegments as int64) * (heightSegments as int64) * 6;
	const _room = try data.checkRoom(vertices, corners);
	const first: int32 = data.vertexCount();
	const slope: float32 = (radiusBottom - radiusTop) / height;
	for (let y = 0; y <= heightSegments; y++) {
		const v: float32 = (y as float32) / (heightSegments as float32);
		const radius: float32 = v * (radiusBottom - radiusTop) + radiusTop;
		for (let x = 0; x <= radialSegments; x++) {
			const u: float32 = (x as float32) / (radialSegments as float32);
			const theta: float32 = x == radialSegments ? 0.0 : u * TAU;
			const point: Vec3 =
				vec3(radius * sinf(theta), height * 0.5 - v * height, radius * cosf(theta));
			const normal: Vec3 = vec3(sinf(theta), slope, cosf(theta)).normalized();
			const _vertex = try addShapeVertex(data, point, normal, { u: u, v: 1.0 - v }, color);
		}
	}
	for (let x = 0; x < radialSegments; x++) {
		for (let y = 0; y < heightSegments; y++) {
			const a: int32 = first + y * (radialSegments + 1) + x;
			const b: int32 = a + radialSegments + 1;
			const c: int32 = b + 1;
			const d: int32 = a + 1;
			if (radiusTop > 0.0 || y != 0) { const _upper = try addTriangle(data, a, b, d); }
			if (radiusBottom > 0.0 || y != heightSegments - 1) {
				const _lower = try addTriangle(data, b, c, d);
			}
		}
	}
	return Result.ok(first);
}

export function addCylinderSides(
	ref data: MeshData,
	radius: float32,
	height: float32,
	centered: boolean,
	color: Rgba,
	sectors: int32,
): Result<int32, MeshError> {
	const _appendable = try data.checkIndexedAppend();
	if (radius <= 0.0 || !Number.isFinite(radius) || height <= 0.0
		|| !Number.isFinite(height) || sectors < 3) {
		return Result.err(MeshError.CylinderParameters);
	}
	const vertices: int64 = (sectors as int64) * 4;
	const _room = try data.checkRoom(vertices, (sectors as int64) * 6);
	const first: int32 = data.vertexCount();
	const low: float32 = centered ? -height * 0.5 : 0.0;
	const high: float32 = centered ? height * 0.5 : height;
	for (let s = 0; s < sectors; s++) {
		for (let corner = 0; corner < 4; corner++) {
			const segment: int32 = s + corner % 2;
			const angle: float32 = segment == sectors ? 0.0
				: TAU * (segment as float32) / (sectors as float32);
			const normal: Vec3 = vec3(cosf(angle), 0.0, sinf(angle));
			const point: Vec3 = vec3(normal.x * radius, corner < 2 ? low : high, normal.z * radius);
			const uv: Uv = {
				u: 1.0 - (segment as float32) / (sectors as float32),
				v: corner < 2 ? 1.0 : 0.0,
			};
			const _vertex = try addShapeVertex(data, point, normal, uv, color);
		}
		const base: int32 = first + s * 4;
		const _first = try addTriangle(data, base, base + 2, base + 1);
		const _second = try addTriangle(data, base + 2, base + 3, base + 1);
	}
	return Result.ok(first);
}

// three.js TorusGeometry (r186 9b4a2ac): a ring in the XY plane around +Z, `radius` from the centre
// to the tube's centre and `tube` the tube's radius, with its vertex order, normals, UVs and faces.
export function addTorus(
	ref data: MeshData,
	radius: float32,
	tube: float32,
	color: Rgba,
	radialSegments: int32,
	tubularSegments: int32,
): Result<int32, MeshError> {
	const _appendable = try data.checkIndexedAppend();
	if (radius <= 0.0 || !Number.isFinite(radius) || tube <= 0.0 || !Number.isFinite(tube)
		|| radialSegments < 3 || tubularSegments < 3) {
		return Result.err(MeshError.TorusParameters);
	}
	const vertices: int64 = ((radialSegments as int64) + 1) * ((tubularSegments as int64) + 1);
	const corners: int64 = (radialSegments as int64) * (tubularSegments as int64) * 6;
	const _room = try data.checkRoom(vertices, corners);
	const first: int32 = data.vertexCount();
	for (let j = 0; j <= radialSegments; j++) {
		const v: float32 = TAU * (j as float32) / (radialSegments as float32);
		for (let i = 0; i <= tubularSegments; i++) {
			const u: float32 = TAU * (i as float32) / (tubularSegments as float32);
			const ring: float32 = radius + tube * cosf(v);
			const point: Vec3 = vec3(ring * cosf(u), ring * sinf(u), tube * sinf(v));
			const centre: Vec3 = vec3(radius * cosf(u), radius * sinf(u), 0.0);
			const normal: Vec3 = (point - centre).normalized();
			const uv: Uv = {
				u: (i as float32) / (tubularSegments as float32),
				v: (j as float32) / (radialSegments as float32),
			};
			const _vertex = try addShapeVertex(data, point, normal, uv, color);
		}
	}
	for (let j = 1; j <= radialSegments; j++) {
		for (let i = 1; i <= tubularSegments; i++) {
			const a: int32 = first + (tubularSegments + 1) * j + i - 1;
			const b: int32 = first + (tubularSegments + 1) * (j - 1) + i - 1;
			const c: int32 = first + (tubularSegments + 1) * (j - 1) + i;
			const d: int32 = first + (tubularSegments + 1) * j + i;
			const _near = try addTriangle(data, a, b, d);
			const _far = try addTriangle(data, b, c, d);
		}
	}
	return Result.ok(first);
}
