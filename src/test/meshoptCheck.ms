import { readFileBytes } from "std/fs";
import { MeshoptFilter, MeshoptMode, PackedView, problem } from "../void3d/gltfPackedView";
import { decodeMeshopt, useMeshopt } from "../void3d/meshopt";
import {
	GltfData, GltfDiagnostic, GltfFileSystem, GltfMaterialImport, bufferUris, decodeDocument, describe, openDocument,
} from "../void3d/gltf";

// CUBES is Khronos glTF-Sample-Assets MeshoptCubeTest (CC0, Arseny Kapoulkine) without its materials:
// every mode and filter of both versions, and the same buffer unpacked beside it. MORPH is Microsoft's
// AnimatedMorphCube (CC0) through gltfpack -cz -noq, for the XOR channel the first lacks.
const FOLDER: string = "tests/fixtures/gltf/meshopt/";

function read(name: string): uint8[] {
	const found = readFileBytes(FOLDER + name);
	if (!found.ok) { console.log(`no fixture ${name}`); unreachable; }
	return [...found.value];
}

let asked: string[] = [];

function decoded(name: string, bytes: uint8[]): Result<GltfData, GltfDiagnostic> {
	const files: GltfFileSystem = {
		exists: (file: string): boolean => true,
		getBytes: (file: string): Vec<uint8> => { asked.push(file); return [...read(file)]; },
	};
	const document = try openDocument(bytes, name);
	return decodeDocument(document, bytes, name, GltfMaterialImport.Legacy, files);
}

function dataOf(name: string): GltfData {
	const result = decoded(name, read(name));
	if (!result.ok) { console.log(result.error.describe()); unreachable; }
	return result.value;
}

// A triangle may start at another of its corners, so each is turned to its least index.
function turned(indices: Readonly<Span<uint16>>): string[] {
	const out: string[] = [];
	for (let i = 0; i < (indices.length as int32); i += 3) {
		const corners = [indices[i] as int32, indices[i + 1] as int32, indices[i + 2] as int32];
		const first = corners[0] <= corners[1] && corners[0] <= corners[2] ? 0 : (corners[1] <= corners[2] ? 1 : 2);
		out.push(`${corners[first]} ${corners[(first + 1) % 3]} ${corners[(first + 2) % 3]}`);
	}
	return out;
}

test "each mode and filter unpacks to what the unpacked buffer beside it holds" {
	asked = [];
	const plain = dataOf("cubes.gltf");
	assert asked.includes("MeshoptCubeTestFallback.bin");
	useMeshopt();
	asked = [];
	const packed = dataOf("cubes.gltf");
	assert !asked.includes("MeshoptCubeTestFallback.bin");
	assert packed.meshes.length == plain.meshes.length && packed.meshes.length > 30;
	for (let m = 0; m < (plain.meshes.length as int32); m++) {
		assert packed.meshes[m].vertices.length == plain.meshes[m].vertices.length;
		for (let i = 0; i < (plain.meshes[m].vertices.length as int32); i++) {
			assert packed.meshes[m].vertices[i] == plain.meshes[m].vertices[i];
		}
		assert turned(packed.meshes[m].indices).join(";") == turned(plain.meshes[m].indices).join(";");
	}
}

test "a stream with the XOR channel unpacks, and its fallback buffer is not asked for" {
	useMeshopt();
	const morph = dataOf("morphXor.glb");
	assert morph.meshes.length == 1 && morph.meshes[0].indices.length == 36;
	for (let i = 0; i < (morph.meshes[0].vertices.length as int32); i++) { assert Number.isFinite(morph.meshes[0].vertices[i]); }
	const document = openDocument(read("cubes.gltf"), "cubes.gltf");
	assert document.ok;
	if (document.ok) { assert bufferUris(document.value).join(" ") == "MeshoptCubeTest.bin"; }
}

function view(changes: { count?: int32; stride?: int32; bytes?: int32; mode?: MeshoptMode; filter?: MeshoptFilter }): PackedView {
	return {
		buffer: 0, byteOffset: 0, byteLength: changes.bytes ?? 100, byteStride: changes.stride ?? 8,
		count: changes.count ?? 6, mode: changes.mode ?? MeshoptMode.Attributes, filter: changes.filter ?? MeshoptFilter.None,
	};
}

test "a view that cannot be unpacked is refused before its bytes are allocated" {
	assert view({}).problem(100, 48, null) == "";
	assert view({}).problem(99, 48, null).includes("past their buffer");
	assert view({}).problem(100, 40, null).includes("is not the view's 40 bytes");
	assert view({}).problem(100, 48, 12).includes("byteStride 12");
	assert view({ stride: 6 }).problem(100, 36, null).includes("multiple of 4");
	assert view({ count: 100000 }).problem(100, 800000, null).includes("too few");
	assert view({ mode: MeshoptMode.Triangles, stride: 2, count: 4 }).problem(100, 8, null).includes("multiple of 3");
	assert view({ mode: MeshoptMode.Triangles, stride: 2, count: 3000 }).problem(100, 6000, null).includes("too few");
	assert view({ mode: MeshoptMode.Indices, stride: 8 }).problem(100, 48, null).includes("2 or 4");
	assert view({ mode: MeshoptMode.Indices, stride: 4, filter: MeshoptFilter.Exponential }).problem(100, 24, null).includes("ATTRIBUTES only");
	assert view({ filter: MeshoptFilter.Quaternion, stride: 4 }).problem(100, 24, null).includes("QUATERNION");
	assert view({ filter: MeshoptFilter.Octahedral, stride: 12 }).problem(100, 72, null).includes("4 or 8");
}

test "a broken stream is an error, wherever it is cut" {
	const file = read("MeshoptCubeTest.bin");
	let refused = 0;
	for (let length = 0; length < 120; length++) {
		let target: uint8[] = new Array<uint8>(192);
		const done = decodeMeshopt(file[0..length], target, 24, 8, MeshoptMode.Attributes, MeshoptFilter.None);
		if (!done.ok) { refused++; }
	}
	assert refused >= 119;
}
