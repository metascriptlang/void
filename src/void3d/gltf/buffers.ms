import { MeshoptDecoder, meshoptDecoder } from "../gltfPackedView";
import { Buffer } from "std/core/buffer";
import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { GltfError, arrayOf, countOf, fieldOf, intField, isNull } from "../gltfJson";
import { GltfAccessorBuffer } from "../gltfAccessor";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import { GltfInputs, fileBytes } from "./inputs";
import { GltfDocument } from "./container";
import { MESHOPT_CAUSE, isFallback } from "./meshoptViews";

// A buffer embedded as a data: URI, in the two media types Bevy's `load_buffers` takes.
function inlineBuffer(uri: string): Result<Vec<uint8>, GltfError> {
	const comma: int32 = uri.indexOf(",") as int32;
	if (comma < 5) { return Result.err(GltfError.Unsupported); }
	const header: string = uri.substring(5, comma);
	if (header != "application/octet-stream;base64" && header != "application/gltf-buffer;base64") {
		return Result.err(GltfError.Unsupported);
	}
	return base64Bytes(uri.substring(comma + 1), GltfError.Unsupported);
}

export function loadBuffer(
	info: JsonValue,
	index: int32,
	fromGlb: boolean,
	supplied: Readonly<Span<uint8>>,
	source: string,
	inputs: Readonly<GltfInputs>,
): Result<GltfAccessorBuffer, GltfDiagnostic> {
	const files = inputs.files;
	const path: string = `$.buffers[${index}]`;
	const uri: JsonValue = fieldOf(info, "uri");
	if (isFallback(info)) {
		if (inputs.meshopt !== null) {
			return Result.ok({ bytes: [], byteLength: intField(info, "byteLength", -1) });
		}
		if (isNull(uri)) { return Result.err(gltfFailure(GltfError.Unsupported, source, path, "", MESHOPT_CAUSE)); }
	}
	const embedded: boolean =
		!isNull(uri) && uri.kind == JsonKind.String && uri.strVal.startsWith("data:");
	let bytes: Vec<uint8> = [];
	if (embedded) {
		if (index == 0 && supplied.length > 0) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, `${path}.uri`,
				"", "a buffer embedded as a data: URI takes no supplied bytes"));
		}
		const decoded = inlineBuffer(uri.strVal);
		if (!decoded.ok) {
			return Result.err(gltfFailure(decoded.error, source, `${path}.uri`, "",
				"a data: URI buffer is base64 application/octet-stream or gltf-buffer"));
		}
		bytes = move decoded.value;
	} else if (!isNull(uri) && (index > 0 || fromGlb || supplied.length == 0) && files !== null) {
		if (uri.kind != JsonKind.String) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, `${path}.uri`));
		}
		const read = fileBytes(files, uri.strVal);
		if (!read.ok) {
			return Result.err(gltfFailure(read.error, source, `${path}.uri`, uri.strVal));
		}
		bytes = move read.value;
	} else if (index > 0) {
		return Result.err(gltfFailure(GltfError.BufferByUri, source, `${path}.uri`));
	} else if (fromGlb && !isNull(uri)) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, `${path}.uri`));
	} else {
		bytes = new Array(supplied.length);
		for (let i = 0; i < supplied.length; i++) { bytes[i] = supplied[i]; }
	}
	const declared: int32 = intField(info, "byteLength", -1);
	if (declared < 0 || declared > (bytes.length as int32)) {
		return Result.err(gltfFailure(GltfError.OutOfRange, source, `${path}.byteLength`));
	}
	return Result.ok({ bytes: move bytes, byteLength: declared });
}

export function base64Bytes(payload: string, malformed: GltfError): Result<Vec<uint8>, GltfError> {
	const chars: int64 = payload.length as int64;
	if (chars > 2147483647) { return Result.err(GltfError.OutOfRange); }
	if (chars == 0 || chars % 4 != 0) { return Result.err(malformed); }
	const padding: int32 = payload.endsWith("==") ? 2 : (payload.endsWith("=") ? 1 : 0);
	const contentChars: int32 = (chars as int32) - padding;
	for (let i = 0; i < contentChars; i++) {
		const code: int32 = payload.charCodeAt(i) as int32;
		if (!((code >= 65 && code <= 90) || (code >= 97 && code <= 122)
			|| (code >= 48 && code <= 57) || code == 43 || code == 47)) {
			return Result.err(malformed);
		}
	}
	const count: int32 = ((chars / 4) * 3) as int32 - padding;
	const decoded = Buffer.fromString(payload, "base64");
	if (decoded.toStringEncoded("base64", 0.0, count as float64) != payload) {
		return Result.err(malformed);
	}
	let bytes: Vec<uint8> = new Array(count);
	for (let i = 0; i < count; i++) {
		bytes[i] = decoded.readUInt8(i as float64) as uint8;
	}
	return Result.ok(move bytes);
}

// The files the document's buffers name, as written.
export function bufferUris(document: GltfDocument, meshopt: MeshoptDecoder | null = meshoptDecoder()): string[] {
	const uris: string[] = [];
	const buffers: JsonValue = arrayOf(document.root, "buffers");
	if (isNull(buffers) || buffers.kind != JsonKind.Array) { return uris; }
	for (let i = 0; i < countOf(buffers); i++) {
		// Nothing reads a fallback once its views are decoded (PlayCanvas meshopt-compression.js:28-33).
		if (meshopt !== null && isFallback(buffers.at(i))) { continue; }
		const uri: JsonValue = fieldOf(buffers.at(i), "uri");
		if (isNull(uri) || uri.kind != JsonKind.String || uri.strVal.startsWith("data:")) { continue; }
		if (!uris.includes(uri.strVal)) { uris.push(uri.strVal); }
	}
	return uris;
}
