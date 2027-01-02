import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { GltfError, arrayOf, countOf, fieldOf, isNull } from "../gltfJson";
import { GltfDiagnostic, GltfPlace, failure, gltfFailure, sourceName } from "./diagnostic";
import { AccessorTable } from "./accessors";
import { DEFAULT_MATERIAL, GltfData, addMesh } from "./data";
import { MaterialRead, MaterialReads, defaultRead } from "./materialRead";
import { drawnMaterial, materialIndexOf } from "./materials";
import { PrimitiveRun, primitivesOf, uniqueName } from "./primitives";
import { loadTriangles } from "./triangles";
import { lineMaterial, lineModeOf, loadLines } from "./lines";
import { MorphRead, addMorph, addMorphPrimitive, hasMorphTargets } from "./morphs";
import { loadSkinMesh } from "./skins";

export function loadMeshes(
	ref data: GltfData, root: JsonValue, table: AccessorTable, ref materials: MaterialReads,
	source: string,
): Result<Vec<PrimitiveRun>, GltfDiagnostic> {
	const meshes: JsonValue = arrayOf(root, "meshes");
	const repeats = new Map<string, int32>();
	let runs: Vec<PrimitiveRun> = [];
	for (let i = 0; i < countOf(meshes); i++) {
		runs.push(try loadMesh(data, meshes.at(i), i, table, materials, repeats, source));
	}
	return Result.ok(move runs);
}

function loadMesh(
	ref data: GltfData, mesh: JsonValue, index: int32, table: AccessorTable,
	ref materials: MaterialReads, repeats: Map<string, int32>, source: string,
): Result<PrimitiveRun, GltfDiagnostic> {
	const location: string = `$.meshes[${index}]`;
	const found = primitivesOf(mesh);
	if (!found.ok) {
		return Result.err(gltfFailure(found.error, source, location, sourceName(mesh)));
	}
	const primitives: JsonValue = found.value;
	const nameField: JsonValue = fieldOf(mesh, "name");
	if (!isNull(nameField) && nameField.kind != JsonKind.String) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, `${location}.name`));
	}
	const base: string = isNull(nameField) ? `mesh_${index}` : nameField.asString();
	let run: PrimitiveRun = {
		names: [], first: data.meshes.length as int32, count: countOf(primitives), morph: -1,
	};
	for (let p = 0; p < run.count; p++) { run.names.push(uniqueName(repeats, base)); }
	let morph: MorphRead = {
		wanted: hasMorphTargets(primitives), targetCount: 0, primitives: [],
	};
	for (let p = 0; p < run.count; p++) {
		const place: GltfPlace = {
			source: source, location: `${location}.primitives[${p}]`, name: base,
		};
		const _loaded = try loadPrimitive(data, primitives.at(p), table, materials, morph, place);
	}
	const place: GltfPlace = { source: source, location: location, name: base };
	run.morph = try addMorph(data, mesh, index, run.first, morph, place);
	return Result.ok(move run);
}

// The material `primitive` is drawn with: the one it names, or the one made for it. The build asks
// the same of each primitive (gltfRows.ms), so a material made here is one it holds the shaders of.
export function primitiveMaterial(
	ref data: GltfData, primitive: JsonValue, ref materials: MaterialReads,
): Result<int32, GltfError> {
	const named: int32 = try materialIndexOf(primitive, materials.named);
	const material: int32 = drawnMaterial(data, materials, named);
	return Result.ok(lineModeOf(primitive) === null ?
		material : lineMaterial(data, materials, material));
}

function loadPrimitive(
	ref data: GltfData, primitive: JsonValue, table: AccessorTable, ref materials: MaterialReads,
	ref morph: MorphRead, place: GltfPlace,
): Result<void, GltfDiagnostic> {
	const drawnWith = primitiveMaterial(data, primitive, materials);
	if (!drawnWith.ok) { return Result.err(place.failure(drawnWith.error, ".material")); }
	const material: int32 = drawnWith.value;
	if (lineModeOf(primitive) !== null) {
		return addLines(data, primitive, table, materials, material, morph.wanted, place);
	}
	const read: MaterialRead =
		material == DEFAULT_MATERIAL ? defaultRead() : materials.reads[material];
	let cause: string = "";
	const drawn = loadTriangles(primitive, read, table, cause);
	if (!drawn.ok) { return Result.err(place.failure(drawn.error, "", cause)); }
	if (morph.wanted) {
		const physical: boolean = read.material.physical !== null;
		const _morphed =
			try addMorphPrimitive(morph, primitive, drawn.value, physical, table, place);
	}
	cause = "skin joints, weights, or palette topology are invalid";
	const skin = loadSkinMesh(primitive, drawn.value, table, cause);
	if (!skin.ok) { return Result.err(place.failure(skin.error, ".attributes", cause)); }
	const _mesh = addMesh(data, drawn.value.mesh, material, skin.value);
	return Result.ok(null);
}

function addLines(
	ref data: GltfData, primitive: JsonValue, table: AccessorTable,
	materials: Readonly<MaterialReads>,
	material: int32, morphed: boolean, place: GltfPlace,
): Result<void, GltfDiagnostic> {
	if (morphed) {
		return Result.err(place.failure(GltfError.Unsupported, "",
			"a POINTS or LINES primitive beside morph targets"));
	}
	let cause: string = "";
	const lines = loadLines(primitive, materials.reads[material], table, cause);
	if (!lines.ok) { return Result.err(place.failure(lines.error, "", cause)); }
	const _mesh = addMesh(data, lines.value, material);
	return Result.ok(null);
}
