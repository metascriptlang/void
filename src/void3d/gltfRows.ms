// The stock rows a glTF file's materials draw in, read at build from the file, as Godot's shader
// baker reads a project's materials (editor/export/shader_baker @a7f39f7).

import { Node, NodeKind, bindSym, createNodeAt, error, expansionFile, stringValue } from "std/meta";
import { readFile } from "std/fs";
import { dirname, join, normalize } from "std/fs/path";
import { FilterMode, Wrap } from "../gpu/state";
import { TextureMipFilter } from "./textureMip";
import { JsonValue } from "std/serialize/json/types";
import { arrayOf, countOf, fieldOf, intValue, isNull } from "./gltfJson";
import { parsedGltf } from "./gltf/container";
import { loadMaterials } from "./gltf/materials";
import { GltfData } from "./gltf/data";
import { GltfMaterialImport } from "./gltf/inputs";
import { gltfProgramOf } from "./gltfScene/programs";
import { ProgramKey } from "./gpu3d";
import { stockEntries } from "./stockKeys";
import { registerStockGroup, registerStockSpec } from "./stockRows";
import { describe } from "./gpu3d";
import { stockRowRegistered } from "./gpu3d/programs";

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

// The entries (stockKeys.ms) of every material of the glTF file `file`: as the file says and, for
// a textured one, as an edit that turns it unlit does. Both import models, since a build does not
// read which one the run asks for.
export @comptime function gltfSpec(file: string, at: Node): string {
	const read = readFile(file);
	if (!read.ok) { error("gltfSpec: there is no file " + file, at); }
	const glb = read.value;
	const text = glb.slice(glb.indexOf("{"), glb.lastIndexOf("}", glb.indexOf("BIN")) + 1);
	const root = parsedGltf(text, file);
	if (!root.ok) { error("gltfSpec: " + root.error.cause, at); }
	const entries: string[] = [];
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
		for (let i = 0; i < (data.materials.length as int32); i++) {
			const material = data.materials[i];
			const mesh = meshAxes(root.value, i);
			let keys: ProgramKey[] = [gltfProgramOf(material)];
			if (material.texture >= 0 && !material.unlit) {
				let edited = material;
				edited.unlit = true;
				edited.pbr = null;
				edited.physical = null;
				keys.push(gltfProgramOf(edited));
			}
			for (const key of keys) {
				for (const entry of stockEntries(key, true, true, mesh)) {
					if (!entries.includes(entry)) { entries.push(entry); }
				}
			}
		}
	}
	return entries.join(";");
}

// The first material of `data` whose program this build cannot make, described; "" when it holds
// them all. A file replaced after the build is caught here, where its name is still known.
export function gltfUnbuiltRow(data: GltfData): string {
	for (const material of data.materials) {
		const key = gltfProgramOf(material);
		if (!stockRowRegistered(key)) { return key.describe(); }
	}
	return "";
}

// gltfRows("../assets/board.glb") registers, in the function that calls it, the rows of that
// file's materials.
// Every row a glTF file's materials and meshes can be drawn with, for a file the build cannot read.
export function registerGltfStock(): void {
	registerStockGroup("LIT", "*", "*");
	registerStockGroup("LIT_TEXTURED", "*", "*");
	registerStockGroup("UNLIT_TEXTURED", "*", "*");
	registerStockGroup("LIT_RESIDENT", "*", "*");
	registerStockGroup("LINE", "*", "*");
}

export macro gltfRows(path: Node): Node {
	const file = normalize(join(dirname(expansionFile()), stringValue(path)));
	const register = bindSym("registerStockSpec");
	if (register == null) { error("gltfRows: registerStockSpec is not in scope", path); }
	const call: Node = createNodeAt(NodeKind.CallExpr,
		{
			callee: register, arguments: [], isDirectCall: true, resolvedOverloadIdx: -1,
		}, path.location);
	call.typeArg = "\"" + gltfSpec(file, path) + "\"";
	return createNodeAt(NodeKind.ExprStmt, { expr: call }, path.location);
}
