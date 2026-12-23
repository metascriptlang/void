import { JsonValue } from "std/serialize/json/types";
import { vec3, Vec3, linearToSrgb } from "../../math/math3d";
import { GltfError, checkedIntField, countOf, fieldOf, hasField, isNull } from "../gltfJson";
import { readsUvSet } from "../gltfPhysical";
import {
	GltfAccessorBuffer,
	GltfAccessorView,
	GltfAccessorSource,
	GltfAccessorShape,
	GltfAccessorRole,
	GltfAccessorIndices,
	fromAccessor as readIndices,
} from "../gltfAccessor";
import { GltfColour, GltfColourError, GltfLinearRgba, fromAccessor } from "../gltfColour";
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
	COMPONENT_UNSIGNED_INT,
	accessorSource,
	isQuantized,
	geometryAttribute,
	indexError,
} from "./accessors";
import { NO_TEXTURE_INDEX, GltfAlphaMode } from "./data";
import { MaterialRead } from "./materialRead";

export function vec3At(values: Readonly<Span<float64>>, i: int32): Vec3 {
	const at: int32 = i * 3;
	return vec3(values[at] as float32, values[at + 1] as float32, values[at + 2] as float32);
}

export function isFiniteVec3(value: Vec3): boolean {
	return Number.isFinite(value.x) && Number.isFinite(value.y) && Number.isFinite(value.z);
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
): Result<void, GltfError> {
	const at: int32 = i * 4;
	const stored: Vec3 = vec3(
		values[at] as float32, values[at + 1] as float32, values[at + 2] as float32,
	);
	const direction: Vec3 = quantized ? unit(stored) : stored;
	const sign: float32 = values[at + 3] as float32;
	if (!isFiniteVec3(direction)) { return Result.err(GltfError.OutOfRange); }
	if (!isUnit(direction) || (sign != 1.0 && sign != -1.0)) {
		return Result.err(GltfError.Unsupported);
	}
	tangents.push(direction.x);
	tangents.push(direction.y);
	tangents.push(direction.z);
	tangents.push(sign);
	return Result.ok(null);
}

// COLOR_0, or none.
export function loadColours(
	attributes: JsonValue,
	count: int32,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
): Result<Vec<GltfLinearRgba>, GltfError> {
	if (!hasField(attributes, "COLOR_0")) { return Result.ok([]); }
	const source: GltfAccessorSource = try accessorSource(accessors,
		try checkedIntField(attributes, "COLOR_0", -1));
	if (source.count < 1) { return Result.err(GltfError.OutOfRange); }
	const denseView = source.bufferView;
	if (denseView !== null && (denseView < 0 || denseView >= countOf(views))) {
		return Result.err(GltfError.Unsupported);
	}
	const decoded = GltfColour.fromAccessor(source, accessorBuffers, accessorViews, count);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfColourError.Count => GltfError.CountMismatch,
			GltfColourError.Bounds | GltfColourError.NonFinite => GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	return Result.ok(decoded.value.values);
}

export function loadMesh(
	primitive: JsonValue,
	read: Readonly<MaterialRead>,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	ref vertexSources: Vec<int32>,
	ref sourceCount: int32,
): Result<MeshData, GltfError> {
	const mode: int32 = try checkedIntField(primitive, "mode", 4);
	const strip: boolean = mode == 5;
	const fan: boolean = mode == 6;
	const connected: boolean = strip || fan;
	if (mode != 4 && !connected) {
		return Result.err(GltfError.Unsupported);
	}
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (isNull(attributes)) { return Result.err(GltfError.Unsupported); }
	const positionSource = try accessorSource(accessors,
		try checkedIntField(attributes, "POSITION", -1));
	const count = positionSource.count;
	if (count < 1) { return Result.err(GltfError.OutOfRange); }
	sourceCount = count;
	const physical = read.material.physical;
	const textured: boolean = physical !== null || read.material.texture != NO_TEXTURE_INDEX;
	let data: MeshData = textured ? MeshData.withUvs() : MeshData.empty();
	if (!data.hasRoomFor(count)) { return Result.err(GltfError.MeshTooLarge); }
	const positions = try positionSource.geometryAttribute(GltfAccessorShape.Vec3, count,
		views, accessorBuffers, accessorViews);
	const flat: boolean = !hasField(attributes, "NORMAL");
	let normalValues: Vec<float64> = [];
	let quantizedNormals: boolean = false;
	if (!flat) {
		const source = try accessorSource(accessors,
			try checkedIntField(attributes, "NORMAL", -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec3, count,
			views, accessorBuffers, accessorViews);
		normalValues = move decoded.values;
		quantizedNormals = source.isQuantized();
	}
	const colors: Vec<GltfLinearRgba> =
		try loadColours(attributes, count, accessors, views, accessorBuffers, accessorViews);
	let uvValues: Vec<float64> = [];
	if (read.realUvs) {
		const set: string = `TEXCOORD_${read.uvSet}`;
		if (isNull(fieldOf(attributes, set))) {
			return Result.err(GltfError.MissingTexCoord);
		}
		const source = try accessorSource(accessors, try checkedIntField(attributes, set, -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec2, count,
			views, accessorBuffers, accessorViews);
		uvValues = move decoded.values;
	}
	const maps = read.material.pbrMaps;
	const secondSet: boolean = physical !== null || (maps !== null && maps.occlusionUvB);
	const readsSecond: boolean = physical === null ? secondSet : physical.readsUvSet(1);
	let uvBValues: Vec<float64> = [];
	if (readsSecond) {
		if (isNull(fieldOf(attributes, "TEXCOORD_1"))) {
			return Result.err(GltfError.MissingTexCoord);
		}
		const source = try accessorSource(accessors,
			try checkedIntField(attributes, "TEXCOORD_1", -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec2, count,
			views, accessorBuffers, accessorViews);
		uvBValues = move decoded.values;
	}
	const tangented: boolean = physical !== null || read.material.normalTexture != NO_TEXTURE_INDEX;
	// physicalShader.ms keeps the factor in its block, where a clip can move it.
	const factor: Rgba = physical === null ? read.factor : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
	let tangentValues: Vec<float64> = [];
	let quantizedTangents: boolean = false;
	if (tangented && !flat && !isNull(fieldOf(attributes, "TANGENT"))) {
		const source = try accessorSource(accessors,
			try checkedIntField(attributes, "TANGENT", -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec4, count,
			views, accessorBuffers, accessorViews);
		tangentValues = move decoded.values;
		quantizedTangents = source.isQuantized();
	}
	let tangents: Vec<float32> = [];
	for (let i = 0; i < count; i++) {
		const position: Vec3 = vec3At(positions.values, i);
		const storedNormal: Vec3 = flat ? vec3(0.0, 0.0, 0.0) : vec3At(normalValues, i);
		const normal: Vec3 = quantizedNormals ? unit(storedNormal) : storedNormal;
		const rgba: GltfLinearRgba = colors.length > 0
			? colors[i] : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		if (!isFiniteVec3(position) || !isFiniteVec3(normal)) {
			return Result.err(GltfError.OutOfRange);
		}
		const uv: Uv = read.realUvs ? uvAt(uvValues, i) : { u: 0.0, v: 0.0 };
		if (!Number.isFinite(uv.u) || !Number.isFinite(uv.v)) {
			return Result.err(GltfError.OutOfRange);
		}
		if (!flat && !isUnit(normal)) {
			return Result.err(GltfError.Unsupported);
		}
		// glTF's COLOR_0 and baseColorFactor are linear; the API's colours are gamma-encoded.
		const color: Rgba = {
			red: linearToSrgb(rgba.red * factor.red),
			green: linearToSrgb(rgba.green * factor.green),
			blue: linearToSrgb(rgba.blue * factor.blue),
			alpha: read.material.alphaMode == GltfAlphaMode.Opaque
				? 1.0
				: rgba.alpha * factor.alpha,
		};
		const added: Result<int32, MeshError> = textured
			? addTexturedVertex(data, position, normal, uv, color)
			: addVertex(data, position, normal, color);
		if (!added.ok) { return Result.err(GltfError.MeshTooLarge); }
		if (tangentValues.length > 0) {
			const _tangent = try pushTangent(tangents, tangentValues, i, quantizedTangents);
		}
	}
	if (!hasField(primitive, "indices")) {
		if (connected ? count < 3 : count % 3 != 0) { return Result.err(GltfError.CountMismatch); }
		if (connected) {
			for (let t = 0; t < count - 2; t++) {
				const odd: int32 = strip ? t % 2 : 0;
				const tri = addTriangle(data, fan ? t + 1 : t + odd,
					fan ? t + 2 : t + 1 - odd, fan ? 0 : t + 2);
				if (!tri.ok) { return Result.err(GltfError.BadIndex); }
			}
		}
	} else {
		const source = try accessorSource(accessors,
			try checkedIntField(primitive, "indices", -1), GltfAccessorRole.Indices);
		if (connected && source.count > 0x7fffffff / 3 + 2) {
			return Result.err(GltfError.MeshTooLarge);
		}
		const indices = GltfAccessorIndices.readIndices(source, accessorBuffers, accessorViews,
			count as uint32);
		if (!indices.ok) { return Result.err(indexError(indices.error)); }
		const corners: int32 = indices.value.values.length as int32;
		if (connected ? corners < 3 : corners % 3 != 0) {
			return Result.err(GltfError.CountMismatch);
		}
		if (source.componentType == COMPONENT_UNSIGNED_INT) { data.wideIndices = []; }
		const step: int32 = connected ? 1 : 3;
		for (let t = 0; t < corners - 2; t += step) {
			const odd: int32 = strip ? t % 2 : 0;
			const a: int32 = fan ? t + 1 : t + odd;
			const b: int32 = fan ? t + 2 : t + 1 - odd;
			const c: int32 = fan ? 0 : t + 2;
			const tri = addTriangle(data, indices.value.values[a] as int32,
				indices.value.values[b] as int32, indices.value.values[c] as int32);
			if (!tri.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	if (flat) {
		if (!duplicateVertices(data, vertexSources).ok || !recomputeNormals(data).ok) {
			return Result.err(GltfError.MeshTooLarge);
		}
	} else {
		for (let i = 0; i < count; i++) { vertexSources.push(i); }
	}
	if (physical !== null && tangentValues.length == 0) {
		// A tangent of 0 has physicalShader.ms take the frame from the uvs' derivatives, as three.js does.
		for (let i = 0; i < data.vertexCount() * 4; i++) { tangents.push(0.0); }
		if (!addGivenTangents(data, tangents).ok) { return Result.err(GltfError.Unsupported); }
	} else if (tangented) {
		let appended: Vec<int32> = [];
		const closed: Result<int32, MeshError> =
			tangentValues.length > 0 ? addGivenTangents(data, tangents) :
				addTangentsWithSources(data, appended);
		if (!closed.ok) { return Result.err(GltfError.Unsupported); }
		for (const vertex of appended) { vertexSources.push(vertexSources[vertex]); }
	}
	if (secondSet) {
		let uvB: Vec<float32> = [];
		for (const source of vertexSources) {
			const uv: Uv = readsSecond ? uvAt(uvBValues, source) : { u: 0.0, v: 0.0 };
			uvB.push(uv.u);
			uvB.push(uv.v);
		}
		const carried: Result<int32, MeshError> = addUvB(data, uvB);
		if (!carried.ok) {
			return Result.err(carried.error == MeshError.UvRange
				? GltfError.OutOfRange : GltfError.MeshTooLarge);
		}
	}
	return Result.ok(data);
}
