import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	arrayOf,
	countOf,
	fieldOf,
	intField,
	intValue,
	isArrayOrAbsent,
	isNull,
} from "../gltfJson";
import { GltfAccessorBuffer } from "../gltfAccessor";
import { AccessorTable, readAccessorViews, validateAttributeStrides } from "./accessors";
import { POINTER, loadAnimations } from "./animations";
import { loadBuffer } from "./buffers";
import { GltfData, GltfVariantMesh } from "./data";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import { unpackMeshes } from "./dracoMeshes";
import { reads, unreadCause } from "./extensions";
import { validateGltfGraph } from "./graph";
import { GltfImageSource, GltfInputs, GltfMaterialImport, GltfRead } from "./inputs";
import { placeInstances } from "./instances";
import { placeLevels } from "./levels";
import { MaterialReads } from "./materialRead";
import { loadMaterials } from "./materials";
import { loadMeshes } from "./meshes";
import { unpackViews } from "./meshoptViews";
import { turnMirrored } from "./mirrored";
import { resolveMorphNodes } from "./morphs";
import { loadNodes } from "./nodes";
import { PrimitiveRun, placePrimitives } from "./primitives";
import { loadSkins } from "./skins";
import { loadTextures } from "./textures";
import { loadVariants } from "./variants";
import { markDataTexels, substituteWhites } from "./whites";

export function decodeGltf(
	root: JsonValue,
	supplied: Readonly<Span<uint8>>,
	fromGlb: boolean,
	source: string,
	materials: GltfMaterialImport,
	inputs: Readonly<GltfInputs>,
): Result<GltfRead, GltfDiagnostic> {
	const _version = try checkVersion(root, source);
	const required: string[] = try requiredExtensions(root, source, materials, inputs);
	const _lists = try checkLists(root, source);
	const table: AccessorTable = try openAccessors(root, supplied, fromGlb, source, inputs);
	let data: GltfData = {
		skins: [], skinMeshes: [], morphs: [], meshes: [], meshMaterials: [], materials: [],
		textures: [], nodes: [], sceneRoots: [], animations: [],
	};
	let left: Vec<GltfImageSource | null> =
		try loadTextures(data, root, table, fromGlb, source, inputs);
	let drawn: MaterialReads = try loadMaterials(data, root, materials, required, source);
	const whites = substituteWhites(data, drawn.reads);
	if (!whites.ok) { return Result.err(gltfFailure(whites.error, source, "$.materials")); }
	markDataTexels(data);
	const runs: Vec<PrimitiveRun> = try loadMeshes(data, root, table, drawn, source);
	const shownAs: Vec<Vec<GltfVariantMesh>> =
		try loadVariants(data, root, runs, drawn.reads, table, source);
	const _nodes = try loadNodes(data, root, source);
	data.skins = try loadSkins(root, data.nodes.length as int32, table, source);
	const _morphed = try resolveMorphNodes(data, runs, source);
	data.animations = try loadAnimations(data, root, table, required.includes(POINTER), source);
	const _instances = try placeInstances(data, arrayOf(root, "nodes"), table, source);
	placePrimitives(data, runs, data.nodes.length as int32);
	for (let i = 0; i < data.nodes.length; i++) {
		const mesh: int32 = data.nodes[i].mesh;
		if (mesh >= 0 && mesh < shownAs.length) { data.nodes[i].variants = shownAs[mesh]; }
	}
	data.sceneRoots = try sceneRoots(root, source);
	const _levels = try placeLevels(data, arrayOf(root, "nodes"), source);
	const valid = validateGltfGraph(data);
	if (!valid.ok) {
		return Result.err(gltfFailure(valid.error, source, "$.nodes", "",
			"node graph, skin references, joint hierarchy, or canonical influences are invalid"));
	}
	const turned = turnMirrored(data);
	if (!turned.ok) { return Result.err(gltfFailure(turned.error, source, "$.nodes")); }
	return Result.ok({ data: move data, left: move left, binaryStart: 0 });
}

function checkVersion(root: JsonValue, source: string): Result<void, GltfDiagnostic> {
	const asset: JsonValue = fieldOf(root, "asset");
	if (isNull(asset)) { return Result.err(gltfFailure(GltfError.NotGltf, source, "$.asset")); }
	if (fieldOf(asset, "version").asString() != "2.0") {
		return Result.err(gltfFailure(GltfError.NotGltf, source, "$.asset.version"));
	}
	return Result.ok(null);
}

function requiredExtensions(
	root: JsonValue, source: string, materials: GltfMaterialImport, inputs: Readonly<GltfInputs>,
): Result<string[], GltfDiagnostic> {
	const required: string[] = [];
	const names: JsonValue = fieldOf(root, "extensionsRequired");
	if (isNull(names)) { return Result.ok(required); }
	if (names.kind != JsonKind.Array) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, "$.extensionsRequired"));
	}
	for (let i = 0; i < countOf(names); i++) {
		const name: JsonValue = names.at(i);
		if (name.kind != JsonKind.String || !reads(name.strVal, materials, inputs)) {
			return Result.err(gltfFailure(GltfError.Unsupported, source,
				`$.extensionsRequired[${i}]`, name.asString(), unreadCause(name.asString())));
		}
		required.push(name.strVal);
	}
	return Result.ok(required);
}

function checkLists(root: JsonValue, source: string): Result<void, GltfDiagnostic> {
	for (const key of [
		"accessors", "bufferViews", "meshes", "nodes", "buffers", "images", "samplers",
		"textures", "materials", "animations", "skins",
	]) {
		if (isArrayOrAbsent(root, key)) { continue; }
		return Result.err(gltfFailure(GltfError.Unsupported, source, "$", "",
			"accessors, views, meshes, nodes, buffers, images, samplers, textures, " +
			"materials, animations and skins must be arrays when present"));
	}
	return Result.ok(null);
}

// The document's buffers and views, those a codec packed already unpacked.
function openAccessors(
	root: JsonValue, supplied: Readonly<Span<uint8>>, fromGlb: boolean, source: string,
	inputs: Readonly<GltfInputs>,
): Result<AccessorTable, GltfDiagnostic> {
	const accessors: JsonValue = arrayOf(root, "accessors");
	const views: JsonValue = arrayOf(root, "bufferViews");
	const meshes: JsonValue = arrayOf(root, "meshes");
	const _strides = try validateAttributeStrides(meshes, accessors, views, source);
	const list: JsonValue = arrayOf(root, "buffers");
	if (countOf(meshes) > 0 && countOf(list) == 0) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, "$.buffers", "",
			"meshes read their vertices from a buffer and the file declares none"));
	}
	let buffers: Vec<GltfAccessorBuffer> = [];
	for (let i = 0; i < countOf(list); i++) {
		buffers.push(try loadBuffer(list.at(i), i, fromGlb, supplied, source, inputs));
	}
	let placed = readAccessorViews(views, buffers);
	if (!placed.ok) {
		return Result.err(gltfFailure(placed.error, source, "$.bufferViews", "",
			"a buffer view names a missing buffer or reaches past its end"));
	}
	let table: AccessorTable = {
		accessors: accessors, views: views,
		buffers: move buffers, accessorViews: move placed.value,
	};
	const _views = try unpackViews(table, source, inputs.meshopt);
	const _meshes = try unpackMeshes(meshes, table, source, inputs.draco);
	return Result.ok(move table);
}

function sceneRoots(root: JsonValue, source: string): Result<Vec<int32>, GltfDiagnostic> {
	const scenes: JsonValue = arrayOf(root, "scenes");
	if (isNull(scenes)) { return Result.err(gltfFailure(GltfError.NotGltf, source, "$.scenes")); }
	const index: int32 = intField(root, "scene", 0);
	const scene: JsonValue = scenes.at(index);
	if (isNull(scene) || scene.kind != JsonKind.Object) {
		return Result.err(gltfFailure(GltfError.NotGltf, source, "$.scene"));
	}
	if (!isArrayOrAbsent(scene, "nodes")) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, `$.scenes[${index}].nodes`));
	}
	const nodes: JsonValue = arrayOf(scene, "nodes");
	let roots: Vec<int32> = [];
	for (let i = 0; i < countOf(nodes); i++) {
		const node: int32 = intValue(nodes.at(i));
		if (node < 0) {
			return Result.err(gltfFailure(GltfError.Unsupported, source,
				`$.scenes[${index}].nodes[${i}]`));
		}
		roots.push(node);
	}
	return Result.ok(move roots);
}
