// The stock rows a glTF file's materials draw in, read at build from the file, as Godot's shader
// baker reads a project's materials (editor/export/shader_baker @a7f39f7).

import { Node, error } from "std/meta";
import { readFile } from "std/fs";
import { FilterMode, Wrap } from "../gpu/state";
import { TextureMipFilter } from "./textureMip";
import { JsonValue } from "std/serialize/json/types";
import { arrayOf, countOf, fieldOf, intValue, isNull } from "./gltfJson";
import { parsedGltf } from "./gltf/container";
import { loadMaterials } from "./gltf/materials";
import { GltfData, GltfMaterial } from "./gltf/data";
import { GltfMaterialImport } from "./gltf/inputs";
import { gltfProgramOf } from "./gltfScene/programs";
import { ProgramKey } from "./gpu3d";
import { stockEntries } from "./stockKeys";
import { describe } from "./gpu3d";
import { declares, stockRowRegistered } from "./gpu3d/programs";

// The mesh features each material of the document is drawn with, by its place in `materials`.
@comptime function meshAxes(root: JsonValue, material: int32): string[] {
	let skinned = false;
	let morphed = false;
	const meshes = arrayOf(root, "meshes");
	for (let i = 0; i < countOf(meshes); i++) {
		const primitives = arrayOf(meshes.at(i), "primitives");
		for (let j = 0; j < countOf(primitives); j++) {
			const primitive = primitives.at(j);
			const named = fieldOf(primitive, "material");
			if (isNull(named) || intValue(named) != material) { continue; }
			if (!isNull(fieldOf(fieldOf(primitive, "attributes"), "JOINTS_0"))) { skinned = true; }
			if (countOf(arrayOf(primitive, "targets")) > 0) { morphed = true; }
		}
	}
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

// The materials of the glTF file `file` under both import models, since a build does not read which
// one the run asks for.
export @comptime function gltfFileMaterials(file: string, at: Node): GltfFileMaterials[] {
	const read = readFile(file);
	if (!read.ok) { error("gltfFileMaterials: there is no file " + file, at); }
	const glb = read.value;
	const text = glb.slice(glb.indexOf("{"), glb.lastIndexOf("}", glb.indexOf("BIN")) + 1);
	const root = parsedGltf(text, file);
	if (!root.ok) { error("gltfFileMaterials: " + root.error.cause, at); }
	const found: GltfFileMaterials[] = [];
	for (const model of [GltfMaterialImport.Pbr, GltfMaterialImport.Legacy]) {
		let data: GltfData = {
			skins: [], skinMeshes: [], morphs: [], meshes: [], meshMaterials: [], materials: [],
			textures: [], nodes: [], sceneRoots: [], animations: [],
		};
		for (let i = 0; i < countOf(arrayOf(root.value, "textures")); i++) {
			data.textures.push({ pixels: [], width: 1, height: 1, filter: FilterMode.Linear,
				minFilter: null, wrap: Wrap.Repeat, wrapV: null, mipFilter: TextureMipFilter.None,
				dataTexels: false });
		}
		const loaded = loadMaterials(data, root.value, model, [], file);
		// The legacy model refuses what only the pbr one reads.
		if (!loaded.ok) { continue; }
		const materials: GltfBuildMaterial[] = [];
		for (let i = 0; i < (data.materials.length as int32); i++) {
			materials.push({ material: data.materials[i], meshes: meshAxes(root.value, i) });
		}
		found.push({ data: data, materials: materials });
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
