import { JsonValue } from "std/serialize/json/types";
import { vec3, Vec3 } from "../../math/math3d";
import { GltfError, checkedIntField, fieldOf, hasField, isNull } from "../gltfJson";
import { GltfAccessorSource, GltfAccessorShape, GltfAccessorRole } from "../gltfAccessor";
import { GltfLinearRgba } from "../gltfColour";
import { finiteVec } from "../colliderMath";
import {
	MeshData,
	MeshError,
	Rgba,
	Uv,
	addVertex,
	addTexturedVertex,
	addTriangle,
	addTangentsWithSources,
	addGivenTangents,
	addUvB,
	duplicateVertices,
	recomputeNormals,
	vertexCount,
	hasRoomFor,
} from "../meshData";
import {
	AccessorTable,
	COMPONENT_UNSIGNED_INT,
	accessorSource,
	isQuantized,
	geometryAttribute,
	indexValues,
} from "./accessors";
import {
	MaterialRead,
	takesUvs,
	takesSecondUvs,
	readsSecondUvs,
	takesTangents,
} from "./materialRead";
import { vec3At, loadColours, vertexColour } from "./vertices";

enum TriangleMode {
	List,
	Strip,
	Fan,
}

function triangleModeOf(mode: int32): TriangleMode | null {
	return match (mode) {
		4 => TriangleMode.List,
		5 => TriangleMode.Strip,
		6 => TriangleMode.Fan,
		_ => null,
	};
}

export struct PrimitiveMesh {
	mesh: MeshData;
	// The primitive's own vertex behind each vertex of `mesh`.
	vertexSources: Vec<int32>;
	sourceCount: int32;
}

export function loadTriangles(
	primitive: JsonValue, read: Readonly<MaterialRead>, table: AccessorTable, ref cause: string,
): Result<PrimitiveMesh, GltfError> {
	const mode = triangleModeOf(try checkedIntField(primitive, "mode", 4));
	if (mode === null) {
		cause = "mode is none of the seven glTF names, 0 to 6";
		return Result.err(GltfError.Unsupported);
	}
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (isNull(attributes)) { return Result.err(GltfError.Unsupported); }
	const position = try table.accessorSource(try checkedIntField(attributes, "POSITION", -1));
	const count: int32 = position.count;
	if (count < 1) { return Result.err(GltfError.OutOfRange); }
	let mesh: MeshData = read.takesUvs() ? MeshData.withUvs() : MeshData.empty();
	if (!mesh.hasRoomFor(count)) { return Result.err(GltfError.MeshTooLarge); }
	const streams: VertexStreams = try readStreams(attributes, position, read, table);
	let tangents: Vec<float32> = [];
	const _vertices = try addVertices(mesh, streams, read, tangents, cause);
	const _triangles = try addTriangles(mesh, primitive, mode, count, table);
	let vertexSources: Vec<int32> = [];
	if (streams.flat) {
		if (!duplicateVertices(mesh, vertexSources).ok || !recomputeNormals(mesh).ok) {
			return Result.err(GltfError.MeshTooLarge);
		}
	} else {
		for (let i = 0; i < count; i++) { vertexSources.push(i); }
	}
	const _tangents = try addTangents(mesh, read, tangents, vertexSources);
	const _uvs = try addSecondUvs(mesh, streams, read, vertexSources);
	return Result.ok({
		mesh: move mesh, vertexSources: move vertexSources, sourceCount: count,
	});
}

// What a primitive's accessors hold, empty where the primitive or its material has no use for it.
struct VertexStreams {
	count: int32;
	positions: Vec<float64>;
	// Without a NORMAL, every triangle is shaded by its own plane.
	flat: boolean;
	normals: Vec<float64>;
	quantizedNormals: boolean;
	colours: Vec<GltfLinearRgba>;
	uvs: Vec<float64>;
	secondUvs: Vec<float64>;
	tangents: Vec<float64>;
	quantizedTangents: boolean;
}

function readStreams(
	attributes: JsonValue, position: GltfAccessorSource, read: Readonly<MaterialRead>,
	table: AccessorTable,
): Result<VertexStreams, GltfError> {
	const count: int32 = position.count;
	let positions = try table.geometryAttribute(position, GltfAccessorShape.Vec3, count);
	let streams: VertexStreams = {
		count: count, positions: move positions.values, flat: !hasField(attributes, "NORMAL"),
		normals: [], quantizedNormals: false, colours: [], uvs: [], secondUvs: [],
		tangents: [], quantizedTangents: false,
	};
	if (!streams.flat) {
		const source = try table.accessorSource(try checkedIntField(attributes, "NORMAL", -1));
		let normals = try table.geometryAttribute(source, GltfAccessorShape.Vec3, count);
		streams.normals = move normals.values;
		streams.quantizedNormals = source.isQuantized();
	}
	streams.colours = try table.loadColours(attributes, count);
	if (read.realUvs) { streams.uvs = try readUvs(attributes, read.uvSet, count, table); }
	if (read.readsSecondUvs()) { streams.secondUvs = try readUvs(attributes, 1, count, table); }
	if (read.takesTangents() && !streams.flat && !isNull(fieldOf(attributes, "TANGENT"))) {
		const source = try table.accessorSource(try checkedIntField(attributes, "TANGENT", -1));
		let tangents = try table.geometryAttribute(source, GltfAccessorShape.Vec4, count);
		streams.tangents = move tangents.values;
		streams.quantizedTangents = source.isQuantized();
	}
	return Result.ok(move streams);
}

function readUvs(
	attributes: JsonValue, set: int32, count: int32, table: AccessorTable,
): Result<Vec<float64>, GltfError> {
	const name: string = `TEXCOORD_${set}`;
	if (isNull(fieldOf(attributes, name))) { return Result.err(GltfError.MissingTexCoord); }
	const source = try table.accessorSource(try checkedIntField(attributes, name, -1));
	let decoded = try table.geometryAttribute(source, GltfAccessorShape.Vec2, count);
	return Result.ok(move decoded.values);
}

function addVertices(
	ref mesh: MeshData, streams: VertexStreams, read: Readonly<MaterialRead>,
	ref tangents: Vec<float32>, ref cause: string,
): Result<void, GltfError> {
	const textured: boolean = read.takesUvs();
	// physicalShader.ms keeps the factor in its block, where a clip can move it.
	const factor: Rgba = read.material.physical === null ?
		read.factor : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
	for (let i = 0; i < streams.count; i++) {
		const position: Vec3 = vec3At(streams.positions, i);
		const stored: Vec3 = streams.flat ? vec3(0.0, 0.0, 0.0) : vec3At(streams.normals, i);
		const normal: Vec3 = streams.quantizedNormals ? unit(stored) : stored;
		if (!finiteVec(position) || !finiteVec(normal)) { return Result.err(GltfError.OutOfRange); }
		const uv: Uv = read.realUvs ? uvAt(streams.uvs, i) : { u: 0.0, v: 0.0 };
		if (!Number.isFinite(uv.u) || !Number.isFinite(uv.v)) {
			return Result.err(GltfError.OutOfRange);
		}
		if (!streams.flat && !isUnit(normal)) {
			cause = `NORMAL of vertex ${i} is not a unit vector`;
			return Result.err(GltfError.Unsupported);
		}
		const color: Rgba = vertexColour(streams.colours, i, factor, read.material.alphaMode);
		const added: Result<int32, MeshError> = textured
			? addTexturedVertex(mesh, position, normal, uv, color)
			: addVertex(mesh, position, normal, color);
		if (!added.ok) { return Result.err(GltfError.MeshTooLarge); }
		if (streams.tangents.length > 0) {
			const _tangent =
				try pushTangent(tangents, streams.tangents, i, streams.quantizedTangents, cause);
		}
	}
	return Result.ok(null);
}

function uvAt(values: Readonly<Span<float64>>, i: int32): Uv {
	const at: int32 = i * 2;
	return { u: values[at] as float32, v: values[at + 1] as float32 };
}

// A normal or tangent stored as integers is a unit vector only to their precision, so it is
// normalized once decoded (KHR_mesh_quantization, "Encoding Quantized Data").
function unit(v: Vec3): Vec3 {
	const length: float32 = Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) as float32;
	return length > 0.0 ? vec3(v.x / length, v.y / length, v.z / length) : v;
}

// As far from unit length as Khronos's validator lets a normal or a tangent be (glTF-Validator
// lib/src/errors.dart:35 @40a561dad).
const UNIT_TOLERANCE: float32 = 0.00674;

function isUnit(v: Vec3): boolean {
	return Math.abs(Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) - 1.0) <= UNIT_TOLERANCE;
}

// glTF 2.0 §3.7.2.1 TANGENT: xyz a unit vector, w the bitangent's sign, +1 or -1.
function pushTangent(
	ref tangents: Vec<float32>,
	values: Readonly<Span<float64>>,
	i: int32,
	quantized: boolean,
	ref cause: string,
): Result<void, GltfError> {
	const at: int32 = i * 4;
	const stored: Vec3 = vec3(
		values[at] as float32, values[at + 1] as float32, values[at + 2] as float32,
	);
	const direction: Vec3 = quantized ? unit(stored) : stored;
	const sign: float32 = values[at + 3] as float32;
	if (!finiteVec(direction)) { return Result.err(GltfError.OutOfRange); }
	if (!isUnit(direction) || (sign != 1.0 && sign != -1.0)) {
		cause = `TANGENT of vertex ${i} is not a unit vector with a w of 1 or -1`;
		return Result.err(GltfError.Unsupported);
	}
	tangents.push(direction.x);
	tangents.push(direction.y);
	tangents.push(direction.z);
	tangents.push(sign);
	return Result.ok(null);
}

function addTriangles(
	ref mesh: MeshData, primitive: JsonValue, mode: TriangleMode, count: int32,
	table: AccessorTable,
): Result<void, GltfError> {
	if (!hasField(primitive, "indices")) {
		if (!wholeTriangles(mode, count)) { return Result.err(GltfError.CountMismatch); }
		if (mode == TriangleMode.List) { return Result.ok(null); }
		return addCorners(mesh, mode, count, []);
	}
	const source = try table.accessorSource(
		try checkedIntField(primitive, "indices", -1), GltfAccessorRole.Indices,
	);
	if (mode != TriangleMode.List && source.count > 0x7fffffff / 3 + 2) {
		return Result.err(GltfError.MeshTooLarge);
	}
	const order: Vec<uint32> = try table.indexValues(source, count);
	const corners: int32 = order.length as int32;
	if (!wholeTriangles(mode, corners)) { return Result.err(GltfError.CountMismatch); }
	if (source.componentType == COMPONENT_UNSIGNED_INT) { mesh.wideIndices = []; }
	return addCorners(mesh, mode, corners, order);
}

function wholeTriangles(mode: TriangleMode, corners: int32): boolean {
	return mode == TriangleMode.List ? corners % 3 == 0 : corners >= 3;
}

// The triangles of `corners` corners: the vertices `order` names, or all of them in turn when it is
// empty.
function addCorners(
	ref mesh: MeshData, mode: TriangleMode, corners: int32, order: Readonly<Span<uint32>>,
): Result<void, GltfError> {
	const fan: boolean = mode == TriangleMode.Fan;
	const step: int32 = mode == TriangleMode.List ? 3 : 1;
	for (let t = 0; t < corners - 2; t += step) {
		const odd: int32 = mode == TriangleMode.Strip ? t % 2 : 0;
		const a: int32 = fan ? t + 1 : t + odd;
		const b: int32 = fan ? t + 2 : t + 1 - odd;
		const c: int32 = fan ? 0 : t + 2;
		const added = order.length == 0 ? addTriangle(mesh, a, b, c) :
			addTriangle(mesh, order[a] as int32, order[b] as int32, order[c] as int32);
		if (!added.ok) { return Result.err(GltfError.BadIndex); }
	}
	return Result.ok(null);
}

function addTangents(
	ref mesh: MeshData, read: Readonly<MaterialRead>, ref tangents: Vec<float32>,
	ref vertexSources: Vec<int32>,
): Result<void, GltfError> {
	if (!read.takesTangents()) { return Result.ok(null); }
	if (tangents.length == 0 && read.material.physical === null) {
		let appended: Vec<int32> = [];
		if (!addTangentsWithSources(mesh, appended).ok) {
			return Result.err(GltfError.Unsupported);
		}
		for (const vertex of appended) { vertexSources.push(vertexSources[vertex]); }
		return Result.ok(null);
	}
	if (tangents.length == 0) {
		// A tangent of 0 has physicalShader.ms take the frame from the uvs' derivatives, as
		// three.js does.
		for (let i = 0; i < mesh.vertexCount() * 4; i++) { tangents.push(0.0); }
	}
	if (!addGivenTangents(mesh, tangents).ok) { return Result.err(GltfError.Unsupported); }
	return Result.ok(null);
}

function addSecondUvs(
	ref mesh: MeshData, streams: VertexStreams, read: Readonly<MaterialRead>,
	vertexSources: Readonly<Span<int32>>,
): Result<void, GltfError> {
	if (!read.takesSecondUvs()) { return Result.ok(null); }
	const real: boolean = read.readsSecondUvs();
	let uvB: Vec<float32> = [];
	for (const source of vertexSources) {
		const uv: Uv = real ? uvAt(streams.secondUvs, source) : { u: 0.0, v: 0.0 };
		uvB.push(uv.u);
		uvB.push(uv.v);
	}
	const carried: Result<int32, MeshError> = addUvB(mesh, uvB);
	if (carried.ok) { return Result.ok(null); }
	return Result.err(carried.error == MeshError.UvRange
		? GltfError.OutOfRange : GltfError.MeshTooLarge);
}
