import {
	MeshoptDecoder,
	PackedView,
	meshoptFilter,
	meshoptMode,
	problem,
} from "../gltfPackedView";
import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { GltfError, countOf, fieldOf, intField, isNull, stringField } from "../gltfJson";
import { GltfAccessorView } from "../gltfAccessor";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import { AccessorTable, MAX_UNPACKED_BYTES } from "./accessors";

const MESHOPT_KHRONOS = "KHR_meshopt_compression";
const MESHOPT_VENDOR = "EXT_meshopt_compression";
export const MESHOPT_CAUSE = "call useMeshopt() from src/void3d/meshopt before loading this file";

export function isMeshopt(name: string): boolean {
	return name == MESHOPT_KHRONOS || name == MESHOPT_VENDOR;
}

// What a view or a buffer says under either name, the Khronos one first; null when neither.
function meshoptOf(value: JsonValue): JsonValue {
	const extensions = fieldOf(value, "extensions");
	const khronos = fieldOf(extensions, MESHOPT_KHRONOS);
	return isNull(khronos) ? fieldOf(extensions, MESHOPT_VENDOR) : khronos;
}

function packedView(view: JsonValue, packed: JsonValue): Result<PackedView, string> {
	const mode = meshoptMode(stringField(packed, "mode"));
	if (mode === null) {
		return Result.err(`mode "${stringField(packed, "mode")}" is not known`);
	}
	const khronos = !isNull(fieldOf(fieldOf(view, "extensions"), MESHOPT_KHRONOS));
	const filter = meshoptFilter(stringField(packed, "filter"), khronos);
	if (filter === null) {
		return Result.err(`filter "${stringField(packed, "filter")}" is not known`);
	}
	return Result.ok({
		buffer: intField(packed, "buffer", -1), byteOffset: intField(packed, "byteOffset", 0),
		byteLength: intField(packed, "byteLength", -1),
		byteStride: intField(packed, "byteStride", -1),
		count: intField(packed, "count", -1), mode: mode, filter: filter,
	});
}

// Gives each packed view a buffer of its own that holds it decoded, as three.js and Babylon do per
// view (GLTFLoader.js:1660 @61de141, EXT_meshopt_compression.pure.ts:52-69 @dafb8b0), so the
// fallback buffer beside it is never read.
export function unpackViews(
	ref table: AccessorTable, source: string, decode: MeshoptDecoder | null,
): Result<void, GltfDiagnostic> {
	if (decode === null) { return Result.ok(null); }
	const written: int32 = table.buffers.length as int32;
	let total: int64 = 0;
	for (let i = 0; i < countOf(table.views); i++) {
		let cause: string = "";
		const unpacked = unpackView(table, i, written, decode, total, cause);
		if (!unpacked.ok) {
			return Result.err(gltfFailure(unpacked.error, source,
				`$.bufferViews[${i}]`, "", cause));
		}
	}
	return Result.ok(null);
}

function unpackView(
	ref table: AccessorTable, index: int32, written: int32, decode: MeshoptDecoder,
	ref total: int64, ref cause: string,
): Result<void, GltfError> {
	const packed = meshoptOf(table.views.at(index));
	const placed: GltfAccessorView = table.accessorViews[index];
	const target: int32 = placed.byteLength;
	if (isNull(packed)) {
		if (placed.byteOffset + target > (table.buffers[placed.buffer].bytes.length as int32)) {
			return Result.err(GltfError.OutOfRange);
		}
		return Result.ok(null);
	}
	const read = packedView(table.views.at(index), packed);
	if (!read.ok) { cause = read.error; return Result.err(GltfError.Unsupported); }
	const view: PackedView = read.value;
	if (view.buffer < 0 || view.buffer >= written) { return Result.err(GltfError.BadReference); }
	cause = view.problem(
		table.buffers[view.buffer].bytes.length as int32, target, placed.byteStride,
	);
	if (cause != "") { return Result.err(GltfError.OutOfRange); }
	total += target;
	if (total > MAX_UNPACKED_BYTES) {
		cause = "the document unpacks to more than 2 GiB";
		return Result.err(GltfError.OutOfRange);
	}
	let decoded: Vec<uint8> = new Array(target);
	const bytes: Readonly<Span<uint8>> =
		table.buffers[view.buffer].bytes[view.byteOffset..view.byteOffset + view.byteLength];
	const done = decode(bytes, decoded, view.count, view.byteStride, view.mode, view.filter);
	if (!done.ok) {
		cause = `its meshopt stream is broken (${done.error.toString()})`;
		return Result.err(GltfError.OutOfRange);
	}
	table.buffers.push({ bytes: move decoded, byteLength: target });
	table.accessorViews[index].buffer = (table.buffers.length as int32) - 1;
	table.accessorViews[index].byteOffset = 0;
	return Result.ok(null);
}

// A buffer that only stands in for packed views where no decoder is.
export function isFallback(buffer: JsonValue): boolean {
	const field = fieldOf(meshoptOf(buffer), "fallback");
	return field.kind == JsonKind.Bool && field.boolVal;
}
