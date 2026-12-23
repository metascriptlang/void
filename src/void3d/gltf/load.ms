import { GltfError } from "../gltfJson";
import { GltfDiagnostic } from "./diagnostic";
import { GltfMaterialImport, importOf, GltfFile, GltfInputs, gltfInputs, GltfRead } from "./inputs";
import { GltfData } from "./data";
import { GltfDocument, parsedGltf, openGlb } from "./container";
import { decodeGltf } from "./decode";

export function loadGltf(
	json: string,
	buffer: Readonly<Span<uint8>>,
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfError> {
	let decoded = loadGltfDetailed(json, buffer, "<memory>", materials, files);
	if (!decoded.ok) { return Result.err(decoded.error.code); }
	return Result.ok(move decoded.value);
}

export function loadGltfDetailed(
	json: string,
	buffer: Readonly<Span<uint8>>,
	source: string = "<memory>",
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfDiagnostic> {
	let read = try decodeGltf(try parsedGltf(json, source), buffer, false, source,
		importOf(materials), gltfInputs(files));
	return Result.ok(move read.data);
}

export function loadGlbDetailed(
	bytes: Readonly<Span<uint8>>,
	source: string = "<memory>",
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfDiagnostic> {
	return decodeDocument(try openGlb(bytes, source), bytes, source, materials, files);
}

// `bytes` are those openDocument read.
export function readDocument(
	document: GltfDocument,
	bytes: Readonly<Span<uint8>>,
	source: string,
	materials: GltfMaterialImport,
	inputs: Readonly<GltfInputs>,
): Result<GltfRead, GltfDiagnostic> {
	let read = try decodeGltf(document.root, bytes[document.binaryStart..document.binaryEnd],
		document.fromGlb, source, materials, inputs);
	read.binaryStart = document.binaryStart;
	return Result.ok(move read);
}

// readDocument with every image decoded.
export function decodeDocument(
	document: GltfDocument,
	bytes: Readonly<Span<uint8>>,
	source: string,
	materials: GltfMaterialImport,
	files: Vec<GltfFile> | null,
): Result<GltfData, GltfDiagnostic> {
	let read = try readDocument(document, bytes, source, importOf(materials), gltfInputs(files));
	return Result.ok(move read.data);
}

export function loadGlb(
	bytes: Readonly<Span<uint8>>,
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfError> {
	let decoded = loadGlbDetailed(bytes, "<memory>", materials, files);
	if (!decoded.ok) { return Result.err(decoded.error.code); }
	return Result.ok(move decoded.value);
}
