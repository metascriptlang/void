import { parseJson } from "std/serialize/json/parser";
import { JsonValue } from "std/serialize/json/types";
import { GltfError } from "../gltfJson";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";

const GLB_MAGIC: uint32 = 0x46546C67;
const GLB_VERSION: uint32 = 2;
const GLB_CHUNK_JSON: uint32 = 0x4E4F534A;
const GLB_CHUNK_BIN: uint32 = 0x004E4942;
const GLB_HEADER_LENGTH: int32 = 12;
const GLB_CHUNK_HEADER_LENGTH: int32 = 8;

// A parsed file: its JSON, and where a .glb's binary chunk lies in it.
export struct GltfDocument {
	root: JsonValue;
	fromGlb: boolean;
	binaryStart: int32;
	binaryEnd: int32;
}

export function parsedGltf(json: string, source: string): Result<JsonValue, GltfDiagnostic> {
	const parsed: Result<JsonValue, string> = parseJson(json);
	if (parsed.ok) { return Result.ok(parsed.value); }
	return Result.err(gltfFailure(GltfError.BadJson, source, "$", "", parsed.error));
}

function uint32At(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (bytes[at] as uint32)
		| ((bytes[at + 1] as uint32) << (8 as uint32))
		| ((bytes[at + 2] as uint32) << (16 as uint32))
		| ((bytes[at + 3] as uint32) << (24 as uint32));
}

// Chunk layout and checks from glTF 2.0.1 §4.4: a JSON chunk first, an optional BIN chunk
// second, every chunk 4-byte aligned, unknown chunks after those two ignored.
export function openGlb(
	bytes: Readonly<Span<uint8>>,
	source: string,
): Result<GltfDocument, GltfDiagnostic> {
	const total: int32 = bytes.length as int32;
	if (total < GLB_HEADER_LENGTH + GLB_CHUNK_HEADER_LENGTH) {
		return Result.err(gltfFailure(GltfError.NotGlb, source, "$.glb.header"));
	}
	if (uint32At(bytes, 0) != GLB_MAGIC || uint32At(bytes, 4) != GLB_VERSION
		|| uint32At(bytes, 8) != (total as uint32)) {
		return Result.err(gltfFailure(GltfError.NotGlb, source, "$.glb.header"));
	}
	let at: int32 = GLB_HEADER_LENGTH;
	let json: string = "";
	let binaryStart: int32 = 0;
	let binaryEnd: int32 = 0;
	let chunk: int32 = 0;
	while (at < total) {
		if (total - at < GLB_CHUNK_HEADER_LENGTH) {
			return Result.err(gltfFailure(GltfError.NotGlb, source, `$.glb.chunks[${chunk}]`));
		}
		const length: uint32 = uint32At(bytes, at);
		const kind: uint32 = uint32At(bytes, at + 4);
		const start: int32 = at + GLB_CHUNK_HEADER_LENGTH;
		if (length > ((total - start) as uint32) || length % (4 as uint32) != 0) {
			const cause: string = `chunk length ${length} at byte ${at} exceeds file bounds ` +
				"or is not 4-byte aligned";
			return Result.err(gltfFailure(GltfError.NotGlb, source,
				`$.glb.chunks[${chunk}]`, "", cause));
		}
		const end: int32 = start + (length as int32);
		if (chunk == 0) {
			if (kind != GLB_CHUNK_JSON) {
				return Result.err(gltfFailure(GltfError.NotGlb, source, "$.glb.chunks[0]", "",
					"first chunk must contain JSON"));
			}
			let text: uint8[] = [];
			for (let i = start; i < end; i++) { text.push(bytes[i]); }
			json = text.asString();
		} else if (chunk == 1 && kind == GLB_CHUNK_BIN) {
			binaryStart = start;
			binaryEnd = end;
		} else if (kind == GLB_CHUNK_JSON || kind == GLB_CHUNK_BIN) {
			return Result.err(gltfFailure(GltfError.NotGlb, source, `$.glb.chunks[${chunk}]`, "",
				"JSON or BIN chunk is duplicated or out of order"));
		}
		at = end;
		chunk += 1;
	}
	return Result.ok({
		root: try parsedGltf(json, source), fromGlb: true,
		binaryStart: binaryStart, binaryEnd: binaryEnd,
	});
}

// A .glb, told by its magic as three.js does (GLTFLoader.js parse), or a .gltf's JSON.
export function openDocument(
	bytes: Readonly<Span<uint8>>,
	source: string,
): Result<GltfDocument, GltfDiagnostic> {
	if (bytes.length >= 4 && uint32At(bytes, 0) == GLB_MAGIC) { return openGlb(bytes, source); }
	let text: uint8[] = [];
	for (const byte of bytes) { text.push(byte); }
	return Result.ok({
		root: try parsedGltf(text.asString(), source), fromGlb: false, binaryStart: 0, binaryEnd: 0,
	});
}
