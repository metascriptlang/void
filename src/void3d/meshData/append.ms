import { Vec3 } from "../../math/math3d";
import { addPoint } from "../bounds";
import { MAX_MESH_VERTICES, MeshData, MeshError, Rgba, Uv } from "./mesh";

export function appendIndex(ref data: MeshData, index: uint32): void {
	if (data.wideIndices === null && index >= 65535) {
		let wide: Vec<uint32> = [];
		for (const previous of data.indices) { wide.push(previous as uint32); }
		data.wideIndices = move wide;
		data.indices = [];
	}
	if (data.wideIndices !== null) { data.wideIndices.push(index); }
	else { data.indices.push(index as uint16); }
}

function pushVector(ref values: Vec<float32>, v: Vec3): void {
	values.push(v.x);
	values.push(v.y);
	values.push(v.z);
}

function pushColor(ref values: Vec<float32>, color: Rgba): void {
	values.push(color.red);
	values.push(color.green);
	values.push(color.blue);
	values.push(color.alpha);
}

// Appends one vertex and returns its index, growing the bounds.
export function addVertex(
	ref data: MeshData,
	position: Vec3,
	normal: Vec3,
	color: Rgba,
): Result<int32, MeshError> {
	if (data.hasSkin) { return Result.err(MeshError.SkinAdded); }
	if (data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	const index: int32 = data.vertexCount();
	if (!data.hasRoomFor(1)) { return Result.err(MeshError.TooManyVertices); }
	pushVector(data.vertices, position);
	pushVector(data.vertices, normal);
	pushColor(data.vertices, color);
	addPoint(data.bounds, position);
	return Result.ok(index);
}

export function addTexturedVertex(
	ref data: MeshData,
	position: Vec3,
	normal: Vec3,
	uv: Uv,
	color: Rgba,
): Result<int32, MeshError> {
	const _textured = try data.checkLitTextured();
	const index: int32 = data.vertexCount();
	if (!data.hasRoomFor(1)) { return Result.err(MeshError.TooManyVertices); }
	pushVector(data.vertices, position);
	pushVector(data.vertices, normal);
	data.vertices.push(uv.u);
	data.vertices.push(uv.v);
	pushColor(data.vertices, color);
	addPoint(data.bounds, position);
	return Result.ok(index);
}

export function checkLitTextured(this data: Readonly<MeshData>): Result<void, MeshError> {
	if (data.hasSkin) { return Result.err(MeshError.SkinAdded); }
	if (!data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	if (data.hasTangents) { return Result.err(MeshError.TangentsAdded); }
	if (data.hasUvB) { return Result.err(MeshError.UvBAdded); }
	return Result.ok(null);
}

export function checkIndexedAppend(this data: Readonly<MeshData>): Result<void, MeshError> {
	if (data.hasSkin) { return Result.err(MeshError.SkinAdded); }
	if (data.hasTangents) { return Result.err(MeshError.TangentsAdded); }
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	if (data.vertexCount() > 0 && !data.isIndexed()) {
		return Result.err(MeshError.UnindexedAppend);
	}
	return Result.ok(null);
}

export function checkColoredAppend(this data: Readonly<MeshData>): Result<void, MeshError> {
	if (data.hasUvs && !data.hasSkin) { return Result.err(MeshError.UvMismatch); }
	return data.checkIndexedAppend();
}

export function checkRoom(
	this data: Readonly<MeshData>,
	vertices: int64,
	corners: int64,
): Result<void, MeshError> {
	if (vertices > (MAX_MESH_VERTICES as int64) || !data.hasRoomFor(vertices as int32)) {
		return Result.err(MeshError.TooManyVertices);
	}
	if (corners > (0x7fffffff as int64) - (data.indexCount() as int64)) {
		return Result.err(MeshError.DrawRange);
	}
	return Result.ok(null);
}

export function addShapeVertex(
	ref data: MeshData,
	position: Vec3,
	normal: Vec3,
	uv: Uv,
	color: Rgba,
): Result<int32, MeshError> {
	return data.hasUvs ? addTexturedVertex(data, position, normal, uv, color)
		: addVertex(data, position, normal, color);
}

// Three vertex indices, counter-clockwise as seen from the front (doorGpu.ms sets CCW winding).
// Returns the index of the triangle it added, as addVertex returns the index of its vertex.
export function addTriangle(
	ref data: MeshData,
	a: int32,
	b: int32,
	c: int32,
): Result<int32, MeshError> {
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	const count: int32 = data.vertexCount();
	if (a < 0 || b < 0 || c < 0 || a >= count || b >= count || c >= count) {
		return Result.err(MeshError.IndexOutOfRange);
	}
	if (data.indexCount() > 0x7fffffff - 3) { return Result.err(MeshError.DrawRange); }
	appendIndex(data, a as uint32);
	appendIndex(data, b as uint32);
	appendIndex(data, c as uint32);
	return Result.ok(data.triangleCount() - 1);
}

// One flat quad: four vertices sharing a normal and a color, two triangles (a b c, a c d).
// That is the spike's pushQuad with the two shared corners written once instead of twice.
export function addQuad(
	ref data: MeshData,
	a: Vec3,
	b: Vec3,
	c: Vec3,
	d: Vec3,
	normal: Vec3,
	color: Rgba,
): Result<int32, MeshError> {
	if (!data.hasRoomFor(4)) { return Result.err(MeshError.TooManyVertices); }
	const first: int32 = try addVertex(data, a, normal, color);
	const second: int32 = try addVertex(data, b, normal, color);
	const third: int32 = try addVertex(data, c, normal, color);
	const fourth: int32 = try addVertex(data, d, normal, color);
	const _lower: int32 = try addTriangle(data, first, second, third);
	const _upper: int32 = try addTriangle(data, first, third, fourth);
	return Result.ok(first);
}

// addQuad over the whole texture: `a b c d` run counter-clockwise from its bottom left, face on.
export function addTexturedQuad(
	ref data: MeshData,
	a: Vec3,
	b: Vec3,
	c: Vec3,
	d: Vec3,
	normal: Vec3,
	color: Rgba,
): Result<int32, MeshError> {
	return addSpannedQuad(data, a, b, c, d, normal, color, { u: 1.0, v: 1.0 });
}

export function addSpannedQuad(
	ref data: MeshData,
	a: Vec3,
	b: Vec3,
	c: Vec3,
	d: Vec3,
	normal: Vec3,
	color: Rgba,
	span: Uv,
): Result<int32, MeshError> {
	if (!data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	if (!data.hasRoomFor(4)) { return Result.err(MeshError.TooManyVertices); }
	const first: int32 = try addTexturedVertex(data, a, normal, { u: 0.0, v: span.v }, color);
	const second: int32 = try addTexturedVertex(data, b, normal, span, color);
	const third: int32 = try addTexturedVertex(data, c, normal, { u: span.u, v: 0.0 }, color);
	const fourth: int32 = try addTexturedVertex(data, d, normal, { u: 0.0, v: 0.0 }, color);
	const _lower: int32 = try addTriangle(data, first, second, third);
	const _upper: int32 = try addTriangle(data, first, third, fourth);
	return Result.ok(first);
}
