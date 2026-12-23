import { DracoDecoder, DracoMesh } from "../gltfPackedMesh";
import { jsonArray, jsonInt, jsonObject } from "std/serialize/json/builder";
import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intField,
	isNull,
	stringField,
} from "../gltfJson";
import { GltfAccessorView } from "../gltfAccessor";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import {
	AccessorTable,
	COMPONENT_UNSIGNED_BYTE,
	COMPONENT_UNSIGNED_SHORT,
	COMPONENT_UNSIGNED_INT,
	MAX_UNPACKED_BYTES,
} from "./accessors";

export const DRACO = "KHR_draco_mesh_compression";
export const DRACO_CAUSE = "call useDraco() from src/void3d/draco before loading this file";

function itemsOf(list: JsonValue): JsonValue[] {
	return list.kind == JsonKind.Array ? [...list.items] : [];
}

// The document's accessors and views, with those of Draco primitives in place of what it says.
class Sources {
	accessors: JsonValue[];
	views: JsonValue[];
	total: int64 = 0;
	private meshOfView: Map<int32, DracoMesh> = new Map<int32, DracoMesh>();

	constructor(accessors: JsonValue, views: JsonValue) {
		this.accessors = itemsOf(accessors);
		this.views = itemsOf(views);
	}

	// Has accessor `index` read `bytes`.
	give(
		index: int32, sink bytes: Vec<uint8>, stride: int32 | null, ref table: AccessorTable,
	): void {
		const length: int32 = bytes.length as int32;
		const buffer: int32 = table.buffers.length as int32;
		this.total += length;
		this.accessors[index] = movedTo(this.accessors[index], this.views.length as int32);
		this.views.push(jsonObject(["buffer"], [jsonInt(buffer)]));
		table.accessorViews.push({
			buffer: buffer, byteOffset: 0, byteLength: length, byteStride: stride, target: null,
		});
		table.buffers.push({ bytes: move bytes, byteLength: length });
	}

	// The mesh in the stream of view `view`.
	unpack(
		view: int32, corners: int32, points: int32, table: AccessorTable, decode: DracoDecoder,
	): Result<DracoMesh, string> {
		const held = this.meshOfView.get(view);
		if (held !== null) { return Result.ok(held); }
		const from: GltfAccessorView = table.accessorViews[view];
		const bytes: Readonly<Span<uint8>> =
			table.buffers[from.buffer].bytes[from.byteOffset..from.byteOffset + from.byteLength];
		const mesh: DracoMesh = try decode(bytes, corners, points);
		this.meshOfView.set(view, mesh);
		return Result.ok(mesh);
	}
}

function componentsOf(accessor: JsonValue): int32 {
	return match (stringField(accessor, "type")) {
		"SCALAR" => 1,
		"VEC2" => 2,
		"VEC3" => 3,
		"VEC4" => 4,
		_ => 0,
	};
}

// `accessor` reading the whole of view `view`.
function movedTo(accessor: JsonValue, view: int32): JsonValue {
	const keys: string[] = ["bufferView"];
	const values: JsonValue[] = [jsonInt(view)];
	if (accessor.kind != JsonKind.Object) { return accessor; }
	for (let i = 0; i < (accessor.keys.length as int32); i++) {
		if (accessor.keys[i] == "bufferView" || accessor.keys[i] == "byteOffset") { continue; }
		keys.push(accessor.keys[i]);
		values.push(accessor.values[i]);
	}
	return jsonObject(keys, values);
}

// The corners as an index accessor of `componentType` holds them; empty when one does not fit.
function indexBytes(indices: readonly int32[], componentType: int32): Vec<uint8> {
	const width: int32 = match (componentType) {
		COMPONENT_UNSIGNED_BYTE => 1,
		COMPONENT_UNSIGNED_SHORT => 2,
		COMPONENT_UNSIGNED_INT => 4,
		_ => 0,
	};
	let bytes: Vec<uint8> = [];
	for (const index of indices) {
		if (width < 4 && index >= 1 << (8 * width)) { return []; }
		for (let i: int32 = 0; i < width; i++) { bytes.push((index >> (8 * i)) as uint8); }
	}
	return bytes;
}

// Gives each accessor of a Draco primitive a view of its own that holds it unpacked, as three.js
// and Babylon hand the attributes of the stream to the primitive (GLTFLoader.js:1941-1996 @61de141,
// KHR_draco_mesh_compression.pure.ts:65-126 @dafb8b0). The document itself stays as it was read.
export function unpackMeshes(
	meshes: JsonValue, ref table: AccessorTable, source: string, decode: DracoDecoder | null,
): Result<void, GltfDiagnostic> {
	const sources = new Sources(table.accessors, table.views);
	for (let m = 0; m < countOf(meshes); m++) {
		const primitives = arrayOf(meshes.at(m), "primitives");
		for (let p = 0; p < countOf(primitives); p++) {
			const packed = fieldOf(fieldOf(primitives.at(p), "extensions"), DRACO);
			if (isNull(packed)) { continue; }
			let cause: string = "";
			const given = unpackPrimitive(primitives.at(p), packed, sources, table, decode, cause);
			if (!given.ok) {
				return Result.err(gltfFailure(given.error, source,
					`$.meshes[${m}].primitives[${p}].extensions.${DRACO}`, "", cause));
			}
		}
	}
	table.accessors = jsonArray(sources.accessors);
	table.views = jsonArray(sources.views);
	return Result.ok(null);
}

function unpackPrimitive(
	primitive: JsonValue, packed: JsonValue, sources: Sources, ref table: AccessorTable,
	decode: DracoDecoder | null, ref cause: string,
): Result<void, GltfError> {
	const count: int32 = countOf(table.accessors);
	const corners: int32 = intField(primitive, "indices", -1);
	const position: int32 = intField(fieldOf(primitive, "attributes"), "POSITION", -1);
	if (corners < 0 || corners >= count || position < 0 || position >= count) {
		cause = "the primitive names no POSITION or no indices";
		return Result.err(GltfError.BadReference);
	}
	if (decode === null) {
		if (hasField(table.accessors.at(position), "bufferView")) { return Result.ok(null); }
		cause = DRACO_CAUSE;
		return Result.err(GltfError.Unsupported);
	}
	if (intField(primitive, "mode", 4) != 4) {
		cause = "only a list of triangles is unpacked";
		return Result.err(GltfError.Unsupported);
	}
	const view: int32 = intField(packed, "bufferView", -1);
	if (view < 0 || view >= countOf(table.views)) { return Result.err(GltfError.BadReference); }
	const points: int32 = intField(table.accessors.at(position), "count", -1);
	const order: JsonValue = table.accessors.at(corners);
	const unpacked = sources.unpack(view, intField(order, "count", -1), points, table, decode);
	if (!unpacked.ok) {
		cause = `its Draco stream does not unpack: ${unpacked.error}`;
		return Result.err(GltfError.OutOfRange);
	}
	const mesh: DracoMesh = unpacked.value;
	let indices = indexBytes(mesh.indices, intField(order, "componentType", -1));
	if (indices.length == 0) {
		cause = "its indices do not fit their accessor's componentType";
		return Result.err(GltfError.BadIndex);
	}
	sources.give(corners, move indices, null, table);
	const _given = try giveAttributes(primitive, packed, mesh, points, sources, table, cause);
	if (sources.total > MAX_UNPACKED_BYTES) {
		cause = "the document unpacks to more than 2 GiB";
		return Result.err(GltfError.OutOfRange);
	}
	return Result.ok(null);
}

function giveAttributes(
	primitive: JsonValue, packed: JsonValue, mesh: DracoMesh, points: int32, sources: Sources,
	ref table: AccessorTable, ref cause: string,
): Result<void, GltfError> {
	const attributes = fieldOf(primitive, "attributes");
	const named = fieldOf(packed, "attributes");
	for (const name of (named.kind == JsonKind.Object ? named.keys : [])) {
		const accessor: int32 = intField(attributes, name, -1);
		const id: int32 = intField(named, name, -1);
		const values = mesh.attributes.find((each): boolean => each.id == id);
		if (accessor < 0 || accessor >= countOf(table.accessors) || values === undefined) {
			cause = `${name} is not in the stream and the primitive`;
			return Result.err(GltfError.BadReference);
		}
		const said = table.accessors.at(accessor);
		if (intField(said, "count", -1) != points || componentsOf(said) != values.components ||
			intField(said, "componentType", -1) != values.componentType) {
			cause = `${name} holds ${points} of ${values.components} components of type ` +
				`${values.componentType}, and its accessor says otherwise`;
			return Result.err(GltfError.CountMismatch);
		}
		const stride: int32 = (values.bytes.length as int32) / points;
		sources.give(accessor, [...values.bytes], stride, table);
	}
	return Result.ok(null);
}
