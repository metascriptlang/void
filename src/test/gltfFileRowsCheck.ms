import { Node, expansionFile, stringValue } from "std/meta";
import { readDir } from "std/fs";
import { dirname, join } from "std/fs/path";
import {
	ObjectFields, addField, arrayNode, integerNode, objectNode, textNode,
} from "../shader/nodes";
import { useDraco } from "../void3d/draco";
import { GltfError, GltfMaterialImport } from "../void3d/gltf";
import { GltfBuildMaterial, gltfFileMaterials, gltfSpecOf } from "../void3d/gltfRows";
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
