import { at } from "std/serialize/json/accessors";
import { Node, expansionFile, stringValue } from "std/meta";
import { mkdir, readDir, readFile, writeFileBytes } from "std/fs";
import { dirname, join } from "std/fs/path";
import {
	ObjectFields, addField, arrayNode, integerNode, objectNode, textNode,
} from "../shader/nodes";
import { useDraco } from "../void3d/draco";
import { GltfError, GltfMaterialImport } from "../void3d/gltf";
import { arrayOf, stringField } from "../void3d/gltfJson";
import {
	GltfBuildMaterial, documentOfText, gltfFileMaterials, gltfSpecOf,
} from "../void3d/gltfRows";
import { useMeshopt } from "../void3d/meshopt";
import { specRows } from "../void3d/stockRows";
import { FileRows, loadedFile, missingRows } from "./gltfFileRows";

@comptime function addFiles(ref files: string[], root: string, folder: string): void {
	for (const name of readDir(join(root, folder))) {
		const path = folder + "/" + name;
		if (name.endsWith(".glb") || name.endsWith(".gltf")) { files.push(path); }
		else if (!name.includes(".")) { addFiles(files, root, path); }
	}
}

// Each glTF file under `folder` of this repository, with the rows a build that reads it holds.
macro filesUnder(folder: Node): Node {
	const root = dirname(dirname(dirname(expansionFile())));
	let files: string[] = [];
	addFiles(files, root, stringValue(folder));
	const out: Node[] = [];
	for (const file of files) {
		let materials: GltfBuildMaterial[] = [];
		for (const model of gltfFileMaterials(join(root, file), folder)) {
			materials = materials.concat(model.materials);
		}
		const spec = gltfSpecOf(materials);
		let one: ObjectFields = { keys: [], values: [] };
		addField(one, "file", textNode(file, folder));
		const rows = specRows(spec, folder).map((row) => integerNode(row, folder));
		addField(one, "rows", arrayNode(rows, folder));
		out.push(objectNode(one, folder));
	}
	return arrayNode(out, folder);
}

// madeMaterials holds what the loader makes a material for (none named, points, lines, an emission
// or relief with no base image), a variant, and in its .glb a name and a chunk length that read as
// the end of the JSON.
const FILES: FileRows[] = filesUnder("tests/fixtures/gltf");

// loadGltfFile alone draws their Basis Universal images.
const LEFT: readonly string[] = ["blockWall.glb", "blockWall.gltf"];

test "a build holds every row the glTF files it read are drawn with" {
	useDraco();
	useMeshopt();
	for (const one of FILES) {
		for (const materials of [
			GltfMaterialImport.Legacy, GltfMaterialImport.Pbr, GltfMaterialImport.Physical,
		]) {
			const data = loadedFile(one.file, materials);
			if (!data.ok) {
				assert LEFT.some((name) => one.file.endsWith(name)) ||
					data.error.code == GltfError.UnsupportedMaterial, `${one.file}: ${data.error.cause}`;
				continue;
			}
			const missing = missingRows(data.value, one.rows);
			for (const line of missing) { console.log(`${one.file} (${materials}): ${line}`); }
			assert missing.length == 0, one.file;
		}
	}
	assert FILES.length >= 12;
}

function word(ref out: uint8[], value: int32): void {
	for (let shift = 0; shift < 32; shift += 8) { out.push(((value >> shift) & 255) as uint8); }
}

// A .glb of `json` and a chunk of `length` bytes, each of them `fill`.
function glbOf(json: string, kind: int32, length: int32, fill: uint8): uint8[] {
	const text: uint8[] = [...json.asBytes()];
	while (text.length % 4 != 0) { text.push(32); }
	let out: uint8[] = [];
	word(out, 0x46546C67);
	word(out, 2);
	word(out, 28 + (text.length as int32) + length);
	word(out, text.length as int32);
	word(out, 0x4E4F534A);
	out = out.concat(text);
	word(out, length);
	word(out, kind);
	for (let i = 0; i < length; i++) { out.push(fill); }
	return out;
}

const BIN_CHUNK: int32 = 0x004E4942;
const OTHER_CHUNK: int32 = 0x7D7D7D7D;

// The names of the document's materials, as the build reads the file `glb` makes.
function namesRead(glb: uint8[]): string {
	const file = "out/gltfFileRows.glb";
	if (!writeFileBytes(file, glb).ok) { return "not written"; }
	const read = readFile(file);
	if (!read.ok) { return "not read"; }
	const root = documentOfText(read.value, file);
	if (!root.ok) { return root.error.cause; }
	return stringField(arrayOf(root.value, "materials").at(0), "name");
}

test "the build finds a .glb's JSON whatever its chunk lengths and bytes are" {
	const name = "đèn CABIN } \u{1F525}";
	const json = `{"asset":{"version":"2.0"},"materials":[{"name":"${name}"}]}`;
	const _made = mkdir("out");
	// Every low byte a length can have, and a second byte that is no UTF-8 or a "}".
	for (let low = 0; low < 256; low += 4) {
		assert namesRead(glbOf(json, BIN_CHUNK, low, 0xFF)) == name, `length ${low}`;
		assert namesRead(glbOf(json, BIN_CHUNK, 0x7D00 + low, 0x80)) == name, `length 7D ${low}`;
		assert namesRead(glbOf(json, BIN_CHUNK, 0xC300 + low, 0x7D)) == name, `length C3 ${low}`;
	}
	assert namesRead(glbOf(json, OTHER_CHUNK, 0x7D00, 0x7D)) == name, "a chunk of another kind";
	assert namesRead(glbOf(json, BIN_CHUNK, 0x7D7D7C, 0xC3)) == name, "past 8 MB";
}
