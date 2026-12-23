import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	arrayOf,
	checkedIntField,
	countOf,
	fieldOf,
	hasField,
	intField,
	intValue,
	optionalIntField,
	stringField,
} from "../gltfJson";
import {
	GltfAccessorBuffer,
	GltfAccessorError,
	GltfAccessorView,
	GltfAccessorSource,
	GltfAccessorShape,
	GltfAccessorRole,
	GltfSparseSource,
	GltfAccessorValues,
	GltfAccessorIndices,
	fromAccessor as readIndices,
	decode,
} from "../gltfAccessor";
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";

// The accessors and the views as the JSON names them, and what stands behind them: the buffers and
// each view's place in one.
export struct AccessorTable {
	accessors: JsonValue;
	views: JsonValue;
	buffers: Vec<GltfAccessorBuffer>;
	accessorViews: Vec<GltfAccessorView>;
}

export const COMPONENT_FLOAT: int32 = 5126;
export const COMPONENT_UNSIGNED_BYTE: int32 = 5121;
export const COMPONENT_UNSIGNED_SHORT: int32 = 5123;
export const COMPONENT_UNSIGNED_INT: int32 = 5125;

export const MAX_UNPACKED_BYTES: int64 = 2147483647;

export function readAccessorViews(
	views: JsonValue,
	buffers: Readonly<Span<GltfAccessorBuffer>>,
): Result<Vec<GltfAccessorView>, GltfError> {
	let result: Vec<GltfAccessorView> = [];
	for (let i = 0; i < countOf(views); i++) {
		const view: JsonValue = views.at(i);
		if (view === null || view.kind != JsonKind.Object) {
			return Result.err(GltfError.Unsupported);
		}
		const buffer: int32 = try checkedIntField(view, "buffer", -1);
		if (buffer < 0 || buffer >= (buffers.length as int32)) {
			return Result.err(GltfError.BadReference);
		}
		const bufferLength: int32 = buffers[buffer].byteLength;
		const offset: int32 = try checkedIntField(view, "byteOffset", 0);
		const length: int32 = try checkedIntField(view, "byteLength", -1);
		if (offset < 0 || length < 0 || offset > bufferLength || length > bufferLength - offset) {
			return Result.err(GltfError.OutOfRange);
		}
		result.push({
			buffer: buffer, byteOffset: offset, byteLength: length,
			byteStride: try optionalIntField(view, "byteStride"),
			target: try optionalIntField(view, "target"),
		});
	}
	return Result.ok(move result);
}

export function accessorSource(
	this table: AccessorTable, index: int32, role: GltfAccessorRole = GltfAccessorRole.Attribute,
): Result<GltfAccessorSource, GltfError> {
	if (index < 0 || index >= countOf(table.accessors)) {
		return Result.err(GltfError.Unsupported);
	}
	const accessor: JsonValue = table.accessors.at(index);
	if (accessor === null || accessor.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const shape: GltfAccessorShape | null = shapeOf(accessor);
	if (shape === null) { return Result.err(GltfError.Unsupported); }
	let normalized: boolean = false;
	if (hasField(accessor, "normalized")) {
		const value: JsonValue = fieldOf(accessor, "normalized");
		if (value === null || value.kind != JsonKind.Bool) {
			return Result.err(GltfError.Unsupported);
		}
		normalized = value.boolVal;
	}
	const sparse: GltfSparseSource | null = try sparseOf(accessor);
	return Result.ok({
		bufferView: try optionalIntField(accessor, "bufferView"),
		byteOffset: try optionalIntField(accessor, "byteOffset"),
		componentType: try checkedIntField(accessor, "componentType", -1),
		shape: shape, normalized: normalized,
		count: try checkedIntField(accessor, "count", -1),
		role: role, sparse: sparse,
	});
}

function shapeOf(accessor: JsonValue): GltfAccessorShape | null {
	return match (stringField(accessor, "type")) {
		"SCALAR" => GltfAccessorShape.Scalar,
		"VEC2" => GltfAccessorShape.Vec2,
		"VEC3" => GltfAccessorShape.Vec3,
		"VEC4" => GltfAccessorShape.Vec4,
		"MAT4" => GltfAccessorShape.Mat4,
		_ => null,
	};
}

function sparseOf(accessor: JsonValue): Result<GltfSparseSource | null, GltfError> {
	if (!hasField(accessor, "sparse")) { return Result.ok(null); }
	const value: JsonValue = fieldOf(accessor, "sparse");
	const indices: JsonValue = fieldOf(value, "indices");
	const replacements: JsonValue = fieldOf(value, "values");
	if (value.kind != JsonKind.Object || indices.kind != JsonKind.Object ||
		replacements.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const sparse: GltfSparseSource = {
		count: try checkedIntField(value, "count", -1),
		indicesView: try checkedIntField(indices, "bufferView", -1),
		indicesByteOffset: try checkedIntField(indices, "byteOffset", 0),
		indicesComponentType: try checkedIntField(indices, "componentType", -1),
		valuesView: try checkedIntField(replacements, "bufferView", -1),
		valuesByteOffset: try checkedIntField(replacements, "byteOffset", 0),
	};
	return Result.ok(sparse as (GltfSparseSource | null));
}

// The component types KHR_mesh_quantization adds to a mesh's attributes; core glTF has the unsigned
// two for texture coordinates.
export function isQuantized(this source: GltfAccessorSource): boolean {
	return source.componentType != COMPONENT_FLOAT &&
		source.componentType != COMPONENT_UNSIGNED_INT;
}

export function geometryAttribute(
	this table: AccessorTable, source: GltfAccessorSource, shape: GltfAccessorShape, count: int32,
): Result<GltfAccessorValues, GltfError> {
	const floats = source.componentType == COMPONENT_FLOAT && !source.normalized;
	if (source.shape != shape || (!floats && !source.isQuantized())) {
		return Result.err(GltfError.Unsupported);
	}
	if (source.count < 1) { return Result.err(GltfError.OutOfRange); }
	if (source.count != count) { return Result.err(GltfError.CountMismatch); }
	const dense = source.bufferView;
	if (dense !== null && (dense < 0 || dense >= countOf(table.views))) {
		return Result.err(GltfError.Unsupported);
	}
	let decoded = GltfAccessorValues.decode(source, table.buffers, table.accessorViews);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfAccessorError.Bounds | GltfAccessorError.NonFinite | GltfAccessorError.Count =>
				GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	return Result.ok(move decoded.value);
}

export enum AnimatedKind {
	// Floats, and an accessor of scalars is not sparse.
	Floats,
	// Floats or normalized integers.
	Numbers,
	// Unsigned bytes that hold 0 or 1.
	Flags,
}

export function animationValues(
	this table: AccessorTable, index: int32, components: int32,
	kind: AnimatedKind = AnimatedKind.Floats,
): Result<Vec<float32>, GltfError> {
	const source = try table.accessorSource(index, GltfAccessorRole.Other);
	const shape: GltfAccessorShape = match (components) {
		1 => GltfAccessorShape.Scalar,
		2 => GltfAccessorShape.Vec2,
		3 => GltfAccessorShape.Vec3,
		_ => GltfAccessorShape.Vec4,
	};
	if (!source.holds(kind) || source.shape != shape ||
		(components == 1 && kind == AnimatedKind.Floats && source.sparse !== null)) {
		return Result.err(GltfError.Unsupported);
	}
	const decoded = GltfAccessorValues.decode(source, table.buffers, table.accessorViews);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfAccessorError.Bounds | GltfAccessorError.Count => GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	let values: Vec<float32> = [];
	for (const value of decoded.value.values) { values.push(value as float32); }
	return Result.ok(move values);
}

function holds(this source: GltfAccessorSource, kind: AnimatedKind): boolean {
	const floats: boolean = source.componentType == COMPONENT_FLOAT;
	return match (kind) {
		AnimatedKind.Floats => floats && !source.normalized,
		AnimatedKind.Numbers => floats != source.normalized,
		AnimatedKind.Flags =>
			source.componentType == COMPONENT_UNSIGNED_BYTE && !source.normalized,
	};
}

// The vertices an accessor of indices names, each below `count`.
export function indexValues(
	this table: AccessorTable, source: GltfAccessorSource, count: int32,
): Result<Vec<uint32>, GltfError> {
	let decoded = GltfAccessorIndices.readIndices(
		source, table.buffers, table.accessorViews, count as uint32,
	);
	if (!decoded.ok) { return Result.err(indexError(decoded.error)); }
	let indices: GltfAccessorIndices = move decoded.value;
	return Result.ok(move indices.values);
}

function indexError(error: GltfAccessorError): GltfError {
	return match (error) {
		GltfAccessorError.Index => GltfError.BadIndex,
		GltfAccessorError.Bounds | GltfAccessorError.Count | GltfAccessorError.NonFinite =>
			GltfError.OutOfRange,
		_ => GltfError.Unsupported,
	};
}

export function validateAttributeStrides(
	meshes: JsonValue,
	accessors: JsonValue,
	views: JsonValue,
	source: string,
): Result<void, GltfDiagnostic> {
	let owners: Vec<int32> = [];
	for (let view = 0; view < countOf(views); view++) { owners.push(-1); }
	for (let mesh = 0; mesh < countOf(meshes); mesh++) {
		const primitives = arrayOf(meshes.at(mesh), "primitives");
		for (let primitive = 0; primitive < countOf(primitives); primitive++) {
			const attributes = fieldOf(primitives.at(primitive), "attributes");
			if (attributes === null || attributes.kind != JsonKind.Object) { continue; }
			for (let attribute = 0; attribute < (attributes.values.length as int32); attribute++) {
				const accessor: int32 = intValue(attributes.values[attribute]);
				if (accessor < 0 || accessor >= countOf(accessors)) {
					return Result.err(gltfFailure(GltfError.Unsupported, source,
						`$.meshes[${mesh}].primitives[${primitive}].attributes.` +
						attributes.keys[attribute], sourceName(meshes.at(mesh)),
						"attribute accessor reference is invalid"));
				}
				const view: int32 = intField(accessors.at(accessor), "bufferView", -1);
				if (view < 0) { continue; }
				if (view >= countOf(views)) {
					return Result.err(gltfFailure(GltfError.Unsupported, source,
						`$.accessors[${accessor}].bufferView`, sourceName(meshes.at(mesh)),
						"attribute references a missing bufferView"));
				}
				if (intField(views.at(view), "byteStride", 0) > 0) { continue; }
				if (owners[view] >= 0 && owners[view] != accessor) {
					return Result.err(gltfFailure(GltfError.Unsupported, source,
						`$.meshes[${mesh}].primitives[${primitive}].attributes.` +
						attributes.keys[attribute], sourceName(meshes.at(mesh)),
						`accessors[${accessor}] shares bufferViews[${view}] with ` +
						`accessors[${owners[view]}] without byteStride`));
				}
				owners[view] = accessor;
			}
		}
	}
	return Result.ok(null);
}
