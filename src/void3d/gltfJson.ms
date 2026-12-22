// Reading a glTF document's JSON: a field, a number or an array, each refused by GltfError when it is
// not what the format says.

import { asNumber, at } from "std/serialize/json/accessors";
import { jsonNull } from "std/serialize/json/builder";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { Vec3, vec3 } from "../math/math3d";

export enum GltfError {
	BadJson,
	NotGltf,
	Unsupported,
	OutOfRange,
	CountMismatch,
	MeshTooLarge,
	BadIndex,
	BadNode,
	NotGlb,
	BadReference,
	ImageByUri,
	BufferByUri,
	FileNotFound,
	BadImage,
	UnsupportedSampler,
	UnsupportedMaterial,
	MissingTexCoord,
}

export const INVALID_INT: int32 = -1;

export function fieldOf(obj: JsonValue, key: string): JsonValue {
	if (obj === null || obj.kind != JsonKind.Object) { return jsonNull(); }
	const count: int32 = obj.keys.length as int32;
	for (let i = 0; i < count; i++) {
		if (obj.keys[i] == key) { return obj.values[i]; }
	}
	return jsonNull();
}

export function countOf(v: JsonValue): int32 {
	if (v === null || v.kind != JsonKind.Array) { return 0; }
	return v.items.length as int32;
}

export function isNull(v: JsonValue): boolean {
	return v === null || v.kind == JsonKind.Null;
}

export function intValue(v: JsonValue): int32 {
	if (v === null || v.kind != JsonKind.Int
		|| v.intVal < (-2147483647 as int64) - 1
		|| v.intVal > (2147483647 as int64)) {
		return INVALID_INT;
	}
	return v.intVal as int32;
}

export function intField(obj: JsonValue, key: string, def: int32): int32 {
	const v: JsonValue = fieldOf(obj, key);
	if (isNull(v)) { return def; }
	return intValue(v);
}

export function arrayOf(obj: JsonValue, key: string): JsonValue {
	const v: JsonValue = fieldOf(obj, key);
	if (v === null || v.kind != JsonKind.Array) { return jsonNull(); }
	return v;
}

export function isArrayOrAbsent(obj: JsonValue, key: string): boolean {
	const v: JsonValue = fieldOf(obj, key);
	return isNull(v) || v.kind == JsonKind.Array;
}

export function hasField(obj: JsonValue, key: string): boolean {
	if (obj === null || obj.kind != JsonKind.Object) { return false; }
	for (const name of obj.keys) { if (name == key) { return true; } }
	return false;
}

export function checkedIntField(obj: JsonValue, key: string, fallback: int32): Result<int32, GltfError> {
	if (!hasField(obj, key)) { return Result.ok(fallback); }
	const value: int32 = intValue(fieldOf(obj, key));
	if (value == INVALID_INT) { return Result.err(GltfError.Unsupported); }
	return Result.ok(value);
}

export function optionalIntField(obj: JsonValue, key: string): Result<int32 | null, GltfError> {
	if (!hasField(obj, key)) { return Result.ok(null); }
	const value: int32 = try checkedIntField(obj, key, 0);
	return Result.ok(value as (int32 | null));
}

export function stringField(value: JsonValue, key: string): string {
	const field = fieldOf(value, key);
	return field.kind == JsonKind.String ? field.strVal : "";
}

export function numberAt(values: JsonValue, index: int32): Result<float32, GltfError> {
	return numberOf(at(values, index));
}

export function numberOf(value: JsonValue): Result<float32, GltfError> {
	if (value === null || (value.kind != JsonKind.Number && value.kind != JsonKind.Int)) {
		return Result.err(GltfError.Unsupported);
	}
	const number: float64 = asNumber(value, 0.0);
	const narrowed: float32 = number as float32;
	if (!Number.isFinite(number) || !Number.isFinite(narrowed)) {
		return Result.err(GltfError.OutOfRange);
	}
	return Result.ok(narrowed);
}

export function unitNumberAt(values: JsonValue, index: int32): Result<float32, GltfError> {
	const value: float32 = try numberAt(values, index);
	if (value < 0.0 || value > 1.0) { return Result.err(GltfError.OutOfRange); }
	return Result.ok(value);
}

// An array of three numbers, or `fallback` when the field is absent.
export function vec3Field(obj: JsonValue, key: string, fallback: Vec3): Result<Vec3, GltfError> {
	if (!hasField(obj, key)) { return Result.ok(fallback); }
	const values: JsonValue = fieldOf(obj, key);
	if (values.kind != JsonKind.Array || countOf(values) != 3) { return Result.err(GltfError.Unsupported); }
	return Result.ok(vec3(try numberAt(values, 0), try numberAt(values, 1), try numberAt(values, 2)));
}

// A number in `least`..`most`, or `fallback` when the field is absent.
export function rangedField(
	obj: JsonValue, key: string, fallback: float32, least: float32, most: float32,
): Result<float32, GltfError> {
	if (!hasField(obj, key)) { return Result.ok(fallback); }
	const value: float32 = try numberOf(fieldOf(obj, key));
	if (value < least || value > most) { return Result.err(GltfError.OutOfRange); }
	return Result.ok(value);
}
