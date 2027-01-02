import { registerGltfStock } from "../gltfRows";
import { GltfData, GltfMaterial, validateGltfGraph, DEFAULT_MATERIAL } from "../gltf";
import {
	DrawContext,
	MeshId,
	MaterialId,
	MeshUploadError,
	addMeshData,
	addImageTexture,
	addTexture,
	requireOpen,
} from "../draw";
import {
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	ProgramKey,
	declares,
	withSkin,
} from "../gpu3d";
import { SkinShape, of } from "../skinGeometry";
import { MeshData } from "../meshData";
import { TextureData, TextureId, TextureUploadError } from "../texture";
import { ImageEntry } from "../../assets/imageLoad";
import { GltfSceneError } from "./error";
import { GltfAssets, releaseHolds } from "./assets";
import { DEFAULT_SOURCE, sourceAt } from "./meshMaterials";
import { isConsistent } from "./documentCheck";
import { gltfProgramOf, declaresPbr } from "./programs";
import { GltfMaterialSetup, pbrValuesOf } from "./blocks";
import { physicalDrawingOf } from "./physical";
import { GltfTextureRoles, NO_ROLES, gltfTextureRoles, madeMaterial } from "./materials";
import { skinnedMorph } from "./skins";

// How the nodes of a document draw a mesh.
enum MeshUse {
	Plain,
	Skinned,
}

// A native build holds only registered shaders, and it cannot read a model handed over while
// running, so every row a glTF file can be drawn with comes along.
export function addGltfAssets(
	context: DrawContext,
	data: GltfData,
	setup: GltfMaterialSetup,
): Result<GltfAssets, GltfSceneError> {
	registerGltfStock();
	return addRegisteredGltfAssets(context, data, setup);
}

// addGltfAssets for a caller that has registered the rows of `data`, by gltfRows of its file or
// as Neon's useGltf does, or that draws every material with one of its own.
export function addRegisteredGltfAssets(
	context: DrawContext,
	data: GltfData,
	setup: GltfMaterialSetup,
): Result<GltfAssets, GltfSceneError> {
	context.requireOpen("addGltfAssets");
	if ((setup.block.length as int32) != MATERIAL_UNIFORM_LENGTH
		|| setup.block[MATERIAL_DOUBLE_SIDED] != 0.0
		|| setup.block[MATERIAL_ALPHA_KILL] != 0.0) {
		return Result.err(GltfSceneError.BadSetup);
	}
	if (!isConsistent(data)) { return Result.err(GltfSceneError.InvalidData); }
	const uses: Vec<BitSet<MeshUse>> = try meshUsesOf(data);
	try requirePrograms(data, setup, uses);
	let assets: GltfAssets = {
		context: context,
		bindings: [],
		meshes: [],
		materials: [],
		textures: [],
		physical: [],
		closed: false,
	};
	const filled: Result<void, GltfSceneError> = fillAssets(assets, data, setup, uses);
	if (!filled.ok) {
		if (!releaseHolds(assets).ok) { unreachable; }
		return Result.err(filled.error);
	}
	return Result.ok(assets);
}

function meshUsesOf(data: GltfData): Result<Vec<BitSet<MeshUse>>, GltfSceneError> {
	let uses: Vec<BitSet<MeshUse>> = [];
	for (let mesh = 0; mesh < data.meshes.length; mesh++) { uses.push(0 as BitSet<MeshUse>); }
	let hasSkin: boolean = false;
	for (const node of data.nodes) {
		if (node.skin === null) {
			if (node.mesh >= 0 && node.mesh < uses.length) {
				uses[node.mesh] = uses[node.mesh].incl(MeshUse.Plain);
			}
			continue;
		}
		hasSkin = true;
		for (const mesh of node.skinMeshes) {
			if (mesh < 0 || mesh >= uses.length || mesh >= data.skinMeshes.length) {
				return Result.err(GltfSceneError.InvalidData);
			}
			if (data.skinMeshes[mesh] === null) { return Result.err(GltfSceneError.InvalidData); }
			uses[mesh] = uses[mesh].incl(MeshUse.Skinned);
		}
	}
	if (hasSkin && !validateGltfGraph(data).ok) { return Result.err(GltfSceneError.InvalidData); }
	return Result.ok(move uses);
}

function requireProgram(key: ProgramKey): Result<void, GltfSceneError> {
	if (key.pbr && !declaresPbr(key)) { return Result.err(GltfSceneError.PbrFeatureRefused); }
	if (!key.pbr && !declares(key)) { return Result.err(GltfSceneError.UndeclaredProgram); }
	return Result.ok(null);
}

function requirePrograms(
	data: GltfData,
	setup: GltfMaterialSetup,
	uses: Readonly<Span<BitSet<MeshUse>>>,
): Result<void, GltfSceneError> {
	const receiveShadows: boolean = setup.receiveShadows ?? true;
	for (let mesh = 0; mesh < uses.length; mesh++) {
		if (!uses[mesh].has(MeshUse.Skinned)) { continue; }
		const source: GltfMaterial = sourceAt(data, data.meshMaterials[mesh]);
		try requireProgram(gltfProgramOf(source, receiveShadows).withSkin());
	}
	for (const material of data.materials) {
		if (material.physical !== null && physicalDrawingOf() === null) {
			return Result.err(GltfSceneError.PhysicalOff);
		}
		const key: ProgramKey = gltfProgramOf(material, receiveShadows);
		try requireProgram(key);
		if (key.pbr && !pbrValuesOf(material, key).ok) {
			return Result.err(GltfSceneError.PbrValueRefused);
		}
	}
	return Result.ok(null);
}

function fillAssets(
	assets: GltfAssets,
	data: GltfData,
	setup: GltfMaterialSetup,
	uses: Readonly<Span<BitSet<MeshUse>>>,
): Result<void, GltfSceneError> {
	try addTextures(assets, data);
	try addMaterials(assets, data, setup);
	let skinMaterials: Vec<MaterialId | null> = [];
	for (const _material of assets.materials) { skinMaterials.push(null); }
	for (let mesh = 0; mesh < (data.meshes.length as int32); mesh++) {
		try bindMesh(assets, data, setup, mesh, uses[mesh], skinMaterials);
	}
	return bindSkinMorphs(assets, data);
}

function addTextures(assets: GltfAssets, data: GltfData): Result<void, GltfSceneError> {
	const context: DrawContext = assets.context;
	const images = data.textureImages;
	for (let i = 0; i < (data.textures.length as int32); i++) {
		const texture: TextureData = data.textures[i];
		const image: ImageEntry | null = images !== null && i < images.length ? images[i] : null;
		const added: Result<TextureId, TextureUploadError> = image === null
			? addTexture(context, texture)
			: addImageTexture(context, image, texture.filter, texture.wrap, texture.mipFilter,
				texture.dataTexels, true, texture.minFilter, texture.wrapV);
		if (!added.ok) { return Result.err(GltfSceneError.TextureRefused); }
		assets.textures.push(added.value);
	}
	return Result.ok(null);
}

// The document's own, then the default one when a mesh names none.
function addMaterials(
	assets: GltfAssets, data: GltfData, setup: GltfMaterialSetup,
): Result<void, GltfSceneError> {
	for (let i = 0; i < data.materials.length; i++) {
		const material: GltfMaterial = data.materials[i];
		const roles: GltfTextureRoles = gltfTextureRoles(material, assets.textures);
		const made: MaterialId = try madeMaterial(assets, i, setup, material, roles);
		assets.materials.push(made);
	}
	if (data.meshMaterials.includes(DEFAULT_MATERIAL)) {
		const made: MaterialId =
			try madeMaterial(assets, DEFAULT_MATERIAL, setup, DEFAULT_SOURCE, NO_ROLES);
		assets.materials.push(made);
	}
	return Result.ok(null);
}

// What draws the mesh: its own vertices for the plain nodes, its skin's for the skinned ones, and
// where only skinned nodes draw it, its skin's alone.
function bindMesh(
	assets: GltfAssets,
	data: GltfData,
	setup: GltfMaterialSetup,
	mesh: int32,
	use: BitSet<MeshUse>,
	ref skinMaterials: Vec<MaterialId | null>,
): Result<void, GltfSceneError> {
	const material: int32 = data.meshMaterials[mesh];
	const index: int32 =
		material == DEFAULT_MATERIAL ? data.materials.length as int32 : material;
	if (!use.has(MeshUse.Skinned)) {
		const held: MeshId = try holdMesh(assets, data.meshes[mesh]);
		assets.bindings.push({
			mesh: held, material: assets.materials[index],
			skinMesh: null, skinMaterial: null, skinShape: null, skinMorph: null,
		});
		return Result.ok(null);
	}
	const skinMaterial: MaterialId =
		try skinMaterialOf(assets, data, setup, material, index, skinMaterials);
	const source = data.skinMeshes[mesh];
	if (source === null) { return Result.err(GltfSceneError.InvalidData); }
	let own: MeshId | null = null;
	if (use.has(MeshUse.Plain)) { own = try holdMesh(assets, data.meshes[mesh]); }
	const skinMesh: MeshId = try holdMesh(assets, source.mesh);
	const shape = SkinShape.of(source.mesh, source.influences);
	if (!shape.ok) { return Result.err(GltfSceneError.InvalidData); }
	assets.bindings.push({
		mesh: own ?? skinMesh, material: own === null ? skinMaterial : assets.materials[index],
		skinMesh: skinMesh, skinMaterial: skinMaterial, skinShape: shape.value, skinMorph: null,
	});
	return Result.ok(null);
}

function holdMesh(assets: GltfAssets, mesh: MeshData): Result<MeshId, GltfSceneError> {
	const added: Result<MeshId, MeshUploadError> = addMeshData(assets.context, mesh);
	if (!added.ok) { return Result.err(GltfSceneError.MeshRefused); }
	assets.meshes.push(added.value);
	return Result.ok(added.value);
}

// The skinned material beside `assets.materials[index]`, made once for every mesh that asks.
function skinMaterialOf(
	assets: GltfAssets,
	data: GltfData,
	setup: GltfMaterialSetup,
	material: int32,
	index: int32,
	ref skinMaterials: Vec<MaterialId | null>,
): Result<MaterialId, GltfSceneError> {
	const known = skinMaterials[index];
	if (known !== null) { return Result.ok(known); }
	const base = assets.context.materials[assets.materials[index].index];
	const roles: GltfTextureRoles = {
		texture: base.texture, emissive: base.emissiveTexture, normal: base.normalTexture,
		metalRough: base.metalRoughTexture, occlusion: base.occlusionTexture,
	};
	const made: MaterialId =
		try madeMaterial(assets, material, setup, sourceAt(data, material), roles, true);
	skinMaterials[index] = made;
	assets.materials.push(made);
	return Result.ok(made);
}

function bindSkinMorphs(assets: GltfAssets, data: GltfData): Result<void, GltfSceneError> {
	for (const node of data.nodes) {
		if (node.skin === null || node.morph === null) { continue; }
		const first: int32 = data.morphs[node.morph].firstPrimitive;
		if (first < 0 || first >= assets.bindings.length) {
			return Result.err(GltfSceneError.InvalidData);
		}
		if (assets.bindings[first].skinMorph !== null) { continue; }
		assets.bindings[first].skinMorph = try skinnedMorph(data, node.morph);
	}
	return Result.ok(null);
}
