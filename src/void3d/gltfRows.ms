// The stock rows a glTF file's materials draw in, read at build from the file, as Godot's shader
// baker reads a project's materials (editor/export/shader_baker @a7f39f7).

import { Node, error } from "std/meta";
import { readFile } from "std/fs";
import { FilterMode, Wrap } from "../gpu/state";
import { TextureMipFilter } from "./textureMip";
import { JsonValue } from "std/serialize/json/types";
import { arrayOf, countOf, fieldOf, isNull } from "./gltfJson";
import { parsedGltf } from "./gltf/container";
import { GltfDiagnostic } from "./gltf/diagnostic";
import { loadMaterials } from "./gltf/materials";
import { primitiveMaterial } from "./gltf/meshes";
import { substituteWhites } from "./gltf/whites";
import { DEFAULT_MATERIAL, GltfData, GltfMaterial } from "./gltf/data";
import { GltfMaterialImport } from "./gltf/inputs";
import { DEFAULT_SOURCE } from "./gltfScene/meshMaterials";
import { gltfProgramOf } from "./gltfScene/programs";
import { stockEntries } from "./stockKeys";
import { describe } from "./gpu3d";
import { declares, stockRowRegistered } from "./gpu3d/programs";

// The mesh features a primitive adds to its material's rows.
@comptime function primitiveAxes(primitive: JsonValue): string[] {
	const skinned = !isNull(fieldOf(fieldOf(primitive, "attributes"), "JOINTS_0"));
	const morphed = countOf(arrayOf(primitive, "targets")) > 0;
	const axes: string[] = [""];
	if (morphed) { axes.push("MORPHED"); }
	if (skinned) { axes.push("SKINNED"); axes.push("SKINNED:JOINT_STORAGE"); }
	if (skinned && morphed) {
		axes.push("SKINNED:MORPHED");
		axes.push("SKINNED:JOINT_STORAGE:MORPHED");
	}
	return axes;
}

// One material of a file and the mesh features it is drawn with.
export struct GltfBuildMaterial {
	material: GltfMaterial;
	meshes: string[];
}

// What the file holds of materials under one material import: `data` has them and their textures,
// `materials` pairs each with its meshes' features.
export struct GltfFileMaterials {
	data: GltfData;
	materials: GltfBuildMaterial[];
}

// The materials `root` is drawn with under `model`, made by the loader's own steps in its order
// (gltf/decode.ms decodeGltf) with no image or vertex read: null where the loader refuses them.
@comptime function materialsUnder(
	root: JsonValue, model: GltfMaterialImport, file: string,
): GltfFileMaterials | null {
	let data: GltfData = {
		skins: [], skinMeshes: [], morphs: [], meshes: [], meshMaterials: [], materials: [],
		textures: [], nodes: [], sceneRoots: [], animations: [],
	};
	for (let i = 0; i < countOf(arrayOf(root, "textures")); i++) {
		data.textures.push({ pixels: [], width: 1, height: 1, filter: FilterMode.Linear,
			minFilter: null, wrap: Wrap.Repeat, wrapV: null, mipFilter: TextureMipFilter.None,
			dataTexels: false });
	}
	const loaded = loadMaterials(data, root, model, [], file);
	if (!loaded.ok) { return null; }
	let drawn = loaded.value;
	if (!substituteWhites(data, drawn.reads).ok) { return null; }
	const axes: string[][] = [];
	for (let i = 0; i < (data.materials.length as int32); i++) { axes.push([""]); }
	const unnamedAxes: string[] = [];
	const meshes = arrayOf(root, "meshes");
	for (let i = 0; i < countOf(meshes); i++) {
		const primitives = arrayOf(meshes.at(i), "primitives");
		for (let j = 0; j < countOf(primitives); j++) {
			const made = primitiveMaterial(data, primitives.at(j), drawn);
			if (!made.ok) { return null; }
			while (axes.length < (data.materials.length as int32)) { axes.push([""]); }
			const drawnBy = made.value == DEFAULT_MATERIAL ? unnamedAxes : axes[made.value];
			for (const axis of primitiveAxes(primitives.at(j))) {
				if (!drawnBy.includes(axis)) { drawnBy.push(axis); }
			}
		}
	}
	// What addGltfAssets draws a mesh with that names no material.
	if (unnamedAxes.length > 0) {
		data.materials.push(DEFAULT_SOURCE);
		axes.push(unnamedAxes);
	}
	const materials: GltfBuildMaterial[] = [];
	for (let i = 0; i < (data.materials.length as int32); i++) {
		materials.push({ material: data.materials[i], meshes: axes[i] });
	}
	return { data: data, materials: materials };
}

const CHUNK_HEADER_BYTES: int32 = 8;

// The document of a glTF file read as text. A macro reads a file's bytes one step each and stops
// past 5 MB (compiler card 2027-01-02-a-macro-reads-a-files-bytes-one-step-each), and as text the
// chunk lengths of a .glb do not survive. Its JSON holds no NUL and the header after it does, so
// the JSON ends before the first, at a "}" with at most a header's bytes behind it, which may be
// "}" too.
export function documentOfText(
	read: string, source: string,
): Result<JsonValue, GltfDiagnostic> {
	if (!read.startsWith("glTF")) { return parsedGltf(read, source); }
	let text = read.slice(read.indexOf("JSON") + 4);
	const header = text.indexOf("\u0000");
	if (header >= 0) { text = text.slice(0, header); }
	const whole = parsedGltf(text.slice(0, text.lastIndexOf("}") + 1), source);
	if (whole.ok) { return whole; }
	for (let i = 0; i < CHUNK_HEADER_BYTES; i++) {
		text = text.slice(0, text.lastIndexOf("}"));
		const shorter = parsedGltf(text.slice(0, text.lastIndexOf("}") + 1), source);
		if (shorter.ok) { return shorter; }
	}
	return whole;
}

// The materials of the glTF file `file` under every import model, since a build does not read which
// one the run asks for.
export @comptime function gltfFileMaterials(file: string, at: Node): GltfFileMaterials[] {
	const read = readFile(file);
	if (!read.ok) { error("gltfFileMaterials: there is no file " + file, at); }
	const root = documentOfText(read.value, file);
	if (!root.ok) { error("gltfFileMaterials: " + file + ": " + root.error.cause, at); }
	const found: GltfFileMaterials[] = [];
	for (const model of [
		GltfMaterialImport.Pbr, GltfMaterialImport.Legacy, GltfMaterialImport.Physical,
	]) {
		const made = materialsUnder(root.value, model, file);
		if (made !== null) { found.push(made!); }
	}
	return found;
}

// The entries (stockKeys.ms) those materials draw in.
export @comptime function gltfSpecOf(materials: GltfBuildMaterial[]): string {
	const entries: string[] = [];
	for (const one of materials) {
		for (const entry of stockEntries(gltfProgramOf(one.material), true, true, one.meshes)) {
			if (!entries.includes(entry)) { entries.push(entry); }
		}
	}
	return entries.join(";");
}

// The first material of `data` whose program this build does not hold, described; "" when it holds
// them all. A key no row declares is left to addGltfAssets, which refuses
// it. A file replaced after the build is caught here, where its name is still known.
export function gltfUnbuiltRow(data: GltfData): string {
	for (const material of data.materials) {
		const key = gltfProgramOf(material);
		if (declares(key) && !stockRowRegistered(key)) { return key.describe(); }
	}
	return "";
}

export { registerGltfStock } from "./gltfStock";
