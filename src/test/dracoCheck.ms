import { readFile, readFileBytes } from "std/fs";
import { decodeDraco, useDraco } from "../void3d/draco";
import {
	GltfData, GltfDiagnostic, GltfFileSystem, GltfMaterialImport, decodeDocument, describe, openDocument,
} from "../void3d/gltf";
import { vertexCount } from "../void3d/meshData";

// Streams google/draco d6c1acf wrote of meshes made for it, one of Khronos' Lantern (CC0) for the
// valence coding, and in expected.txt what its own decoder
// reads back: indices, vertices, a hash of the indices, and of each attribute `id:type:components:hash`.
// Between them: both ways to store triangles, both edge codings, both traversals, holes, seams and
// several parts, every prediction, raw, integer and quantized values.
const FOLDER: string = "tests/fixtures/gltf/draco/";
// An accessor's component types in the order of Draco's DataType.
const TYPES: int32[] = [5120, 5121, 5122, 5123, 0, 5125, 0, 0, 5126];

function read(name: string): uint8[] {
	const found = readFileBytes(FOLDER + name);
	if (!found.ok) { console.log(`no fixture ${name}`); unreachable; }
	return [...found.value];
}

struct Expected {
	file: string;
	corners: int32;
	points: int32;
	hashes: string;
}

function expected(): Expected[] {
	const found = readFile(FOLDER + "expected.txt");
	if (!found.ok) { unreachable; }
	return found.value.trim().split("\n").map((line: string): Expected => {
		const words = line.split(" ");
		return {
			file: words[0], corners: parseInt(words[1]) as int32, points: parseInt(words[2]) as int32,
			hashes: words.slice(3).join(" "),
		};
	});
}

// FNV-1a.
function hashed(bytes: Readonly<Span<uint8>>): uint32 {
	let hash: uint32 = 2166136261;
	for (let i: int32 = 0; i < (bytes.length as int32); i++) { hash = (hash ^ (bytes[i] as uint32)) * 16777619; }
	return hash;
}

test "each stream unpacks to the bytes Google's decoder gives" {
	const streams = expected();
	assert streams.length == 9;
	for (const stream of streams) {
		const mesh = decodeDraco(read(stream.file), stream.corners, stream.points);
		if (!mesh.ok) { console.log(`${stream.file}: ${mesh.error}`); }
		assert mesh.ok;
		if (!mesh.ok) { return; }
		const flat: uint8[] = [];
		for (const index of mesh.value.indices) {
			for (let i: int32 = 0; i < 4; i++) { flat.push((index >> (8 * i)) as uint8); }
		}
		const said = [`${hashed(flat)}`];
		for (const values of mesh.value.attributes) {
			said.push(`${values.id}:${TYPES.indexOf(values.componentType) + 1}:${values.components}:${hashed(values.bytes)}`);
		}
		assert said.join(" ") == stream.hashes;
	}
}

test "a stream cut short, or of another size than its accessors say, is refused with a reason" {
	const stream = expected()[0];
	const whole = read(stream.file);
	for (let kept: int32 = 0; kept < (whole.length as int32); kept += 7) {
		assert !decodeDraco(whole.slice(0, kept), stream.corners, stream.points).ok;
	}
	const fewer = decodeDraco(whole, stream.corners - 3, stream.points);
	assert !fewer.ok && fewer.error.includes("triangles");
	const more = decodeDraco(whole, stream.corners, stream.points + 1);
	assert !more.ok && more.error.includes("vertices");
	const huge = decodeDraco(whole, 805306368, 3);
	assert !huge.ok && huge.error.includes("too short");
}

// A broken stream may still unpack to something; it never stops the program.
test "a stream with broken bytes is refused or unpacked, and the program goes on" {
	let seed: uint32 = 7;
	let refused = 0;
	for (const stream of expected()) {
		const whole = read(stream.file);
		for (let turn = 0; turn < 40; turn++) {
			const broken = whole.slice();
			for (let i = 0; i < 3; i++) {
				seed = seed * 1664525 + 1013904223;
				broken[((seed >> 8) % (broken.length as uint32)) as int32] = (seed >> 24) as uint8;
			}
			if (!decodeDraco(broken, stream.corners, stream.points).ok) { refused++; }
		}
	}
	assert refused > 100;
}

const BOUNDS: string = ',"min":[-9,-9,-9],"max":[9,9,9]';

function documentOf(stream: Expected, bytes: int32, extra: string): uint8[] {
	const accessor = (count: int32, type: int32, shape: string, bounds: string = ""): string =>
		`{"count":${count},"componentType":${type},"type":"${shape}"${bounds}}`;
	const json = `{"asset":{"version":"2.0"},"extensionsUsed":["KHR_draco_mesh_compression"],${extra}
		"buffers":[{"uri":"${stream.file}","byteLength":${bytes}}],"bufferViews":[{"buffer":0,"byteLength":${bytes}}],
		"accessors":[${accessor(stream.corners, 5123, "SCALAR")},${accessor(stream.points, 5126, "VEC3", BOUNDS)},
		${accessor(stream.points, 5126, "VEC3")}],
		"meshes":[{"primitives":[{"indices":0,"attributes":{"POSITION":1,"NORMAL":2},
			"extensions":{"KHR_draco_mesh_compression":{"bufferView":0,"attributes":{"POSITION":0,"NORMAL":1}}}}]}],
		"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}],"scene":0}`;
	return [...json.asBytes()];
}

function decoded(stream: Expected, extra: string): Result<GltfData, GltfDiagnostic> {
	const files: GltfFileSystem = {
		exists: (file: string): boolean => true,
		getBytes: (file: string): Vec<uint8> => [...read(file)],
	};
	const bytes = documentOf(stream, read(stream.file).length as int32, extra);
	return decodeDocument(try openDocument(bytes, "packed.gltf"), bytes, "packed.gltf", GltfMaterialImport.Legacy, files);
}

test "a glTF names what to call for a Draco mesh, then opens it with the vertices the stream holds" {
	const stream = expected().find((each: Expected): boolean => each.file == "sequentialRaw.drc")!;
	const required = '"extensionsRequired":["KHR_draco_mesh_compression"],';
	for (const extra of [required, ""]) {
		const before = decoded(stream, extra);
		assert !before.ok && before.error.describe().includes("useDraco()");
	}
	useDraco();
	const after = decoded(stream, required);
	if (!after.ok) { console.log(after.error.describe()); }
	assert after.ok && after.value.meshes.length == 1 && after.value.meshes[0].vertexCount() == stream.points;
	assert after.value.meshes[0].indices.length == stream.corners;
}
