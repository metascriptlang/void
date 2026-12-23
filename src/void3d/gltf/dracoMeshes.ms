import { DracoDecoder, DracoMesh } from "../gltfPackedMesh";
import { jsonInt, jsonObject } from "std/serialize/json/builder";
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
import { GltfAccessorBuffer, GltfAccessorView } from "../gltfAccessor";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import {
	COMPONENT_UNSIGNED_BYTE,
	COMPONENT_UNSIGNED_SHORT,
	COMPONENT_UNSIGNED_INT,
	MAX_UNPACKED_BYTES,
} from "./accessors";

export const DRACO = "KHR_draco_mesh_compression";
export const DRACO_CAUSE = "call useDraco() from src/void3d/draco before loading this file";

function itemsOf(list: JsonValue): JsonValue[] { return list.kind == JsonKind.Array ? [...list.items] : []; }

// The document's accessors and views, with those of Draco primitives in place of what it says.
export class Sources {
	accessors: JsonValue[];
	views: JsonValue[];
	total: int64 = 0;

	constructor(accessors: JsonValue, views: JsonValue) {
		this.accessors = itemsOf(accessors);
		this.views = itemsOf(views);
	}

	// Has accessor `index` read `bytes`.
	give(
		index: int32, sink bytes: Vec<uint8>, stride: int32 | null,
		ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	): void {
		const length: int32 = bytes.length as int32;
		const buffer: int32 = buffers.length as int32;
		this.total += length;
		this.accessors[index] = movedTo(this.accessors[index], this.views.length as int32);
		this.views.push(jsonObject(["buffer"], [jsonInt(buffer)]));
		accessorViews.push({ buffer: buffer, byteOffset: 0, byteLength: length, byteStride: stride, target: null });
		buffers.push({ bytes: move bytes, byteLength: length });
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

// Gives each accessor of a Draco primitive a view of its own that holds it unpacked, as three.js and
// Babylon hand the attributes of the stream to the primitive (GLTFLoader.js:1941-1996 @61de141,
// KHR_draco_mesh_compression.pure.ts:65-126 @dafb8b0). The document itself stays as it was read.
export function unpackMeshes(
	meshes: JsonValue,
	accessors: JsonValue,
	views: JsonValue,
	source: string,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	decode: DracoDecoder | null,
): Result<Sources, GltfDiagnostic> {
	const sources = new Sources(accessors, views);
	const read: Map<int32, DracoMesh> = new Map<int32, DracoMesh>();
	for (let m = 0; m < countOf(meshes); m++) {
		const primitives = arrayOf(meshes.at(m), "primitives");
		for (let p = 0; p < countOf(primitives); p++) {
			const primitive = primitives.at(p);
			const packed = fieldOf(fieldOf(primitive, "extensions"), DRACO);
			if (isNull(packed)) { continue; }
			const at: string = `$.meshes[${m}].primitives[${p}].extensions.${DRACO}`;
			const attributes = fieldOf(primitive, "attributes");
			const corners: int32 = intField(primitive, "indices", -1);
			const position: int32 = intField(attributes, "POSITION", -1);
			if (corners < 0 || corners >= countOf(accessors) || position < 0 || position >= countOf(accessors)) {
				return Result.err(gltfFailure(GltfError.BadReference, source, at, "", "the primitive names no POSITION or no indices"));
			}
			if (decode === null) {
				if (hasField(accessors.at(position), "bufferView")) { continue; }
				return Result.err(gltfFailure(GltfError.Unsupported, source, at, "", DRACO_CAUSE));
			}
			if (intField(primitive, "mode", 4) != 4) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, at, "", "only a list of triangles is unpacked"));
			}
			const view: int32 = intField(packed, "bufferView", -1);
			if (view < 0 || view >= countOf(views)) { return Result.err(gltfFailure(GltfError.BadReference, source, at)); }
			const points: int32 = intField(accessors.at(position), "count", -1);
			const held = read.get(view);
			let mesh: DracoMesh;
			if (held !== null) {
				mesh = held;
			} else {
				const from: GltfAccessorView = accessorViews[view];
				const bytes: Readonly<Span<uint8>> = buffers[from.buffer].bytes[from.byteOffset..from.byteOffset + from.byteLength];
				const done = decode(bytes, intField(accessors.at(corners), "count", -1), points);
				if (!done.ok) {
					return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", `its Draco stream does not unpack: ${done.error}`));
				}
				mesh = done.value;
				read.set(view, mesh);
			}
			let indices = indexBytes(mesh.indices, intField(accessors.at(corners), "componentType", -1));
			if (indices.length == 0) {
				return Result.err(gltfFailure(GltfError.BadIndex, source, at, "", "its indices do not fit their accessor's componentType"));
			}
			sources.give(corners, move indices, null, buffers, accessorViews);
			const named = fieldOf(packed, "attributes");
			for (const name of (named.kind == JsonKind.Object ? named.keys : [])) {
				const accessor: int32 = intField(attributes, name, -1);
				const id: int32 = intField(named, name, -1);
				const values = mesh.attributes.find((each): boolean => each.id == id);
				if (accessor < 0 || accessor >= countOf(accessors) || values === undefined) {
					return Result.err(gltfFailure(GltfError.BadReference, source, at, "", `${name} is not in the stream and the primitive`));
				}
				const said = accessors.at(accessor);
				if (intField(said, "count", -1) != points || componentsOf(said) != values.components ||
					intField(said, "componentType", -1) != values.componentType) {
					return Result.err(gltfFailure(GltfError.CountMismatch, source, at, "",
						`${name} holds ${points} of ${values.components} components of type ${values.componentType}, and its accessor says otherwise`));
				}
				sources.give(accessor, [...values.bytes], (values.bytes.length as int32) / points, buffers, accessorViews);
			}
			if (sources.total > MAX_UNPACKED_BYTES) {
				return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", "the document unpacks to more than 2 GiB"));
			}
		}
	}
	return Result.ok(sources);
}
