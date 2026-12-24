import { GltfData, GltfMaterial, validateGltfGraph, DEFAULT_MATERIAL } from "../gltf";
import {
	DrawContext,
	MeshId,
	MaterialId,
	MeshUploadError,
	HandleError,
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
import { DEFAULT_SOURCE, usesDefaultMaterial } from "./meshMaterials";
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

function undone(
	context: DrawContext,
	assets: GltfAssets,
	error: GltfSceneError,
): Result<GltfAssets, GltfSceneError> {
	const released: Result<void, HandleError> = releaseHolds(assets);
	if (!released.ok) { unreachable; }
	return Result.err(error);
}

export function addGltfAssets(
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
	for (let mesh = 0; mesh < uses.length; mesh++) {
		if (!uses[mesh].has(MeshUse.Skinned)) { continue; }
		const material: int32 = data.meshMaterials[mesh];
		const source: GltfMaterial = material == DEFAULT_MATERIAL
			? DEFAULT_SOURCE : data.materials[material];
		const skinned: ProgramKey = gltfProgramOf(source, (setup.receiveShadows ?? true)).withSkin();
		if (skinned.pbr) {
			if (!declaresPbr(skinned)) { return Result.err(GltfSceneError.PbrFeatureRefused); }
		} else if (!declares(skinned)) {
			return Result.err(GltfSceneError.UndeclaredProgram);
		}
	}
	for (const material of data.materials) {
		if (material.physical !== null && physicalDrawingOf() === null) { return Result.err(GltfSceneError.PhysicalOff); }
		const key: ProgramKey = gltfProgramOf(material, (setup.receiveShadows ?? true));
		if (key.pbr) {
			if (!declaresPbr(key)) { return Result.err(GltfSceneError.PbrFeatureRefused); }
			if (!pbrValuesOf(material, key).ok) {
				return Result.err(GltfSceneError.PbrValueRefused);
			}
			continue;
		}
		if (!declares(key)) { return Result.err(GltfSceneError.UndeclaredProgram); }
	}
	let assets: GltfAssets = {
		context: context,
		bindings: [],
		meshes: [],
		materials: [],
		textures: [],
		physical: [],
		closed: false,
	};
	const images = data.textureImages;
	for (let i = 0; i < (data.textures.length as int32); i++) {
		const texture: TextureData = data.textures[i];
		const image: ImageEntry | null = images !== null && i < images.length ? images[i] : null;
		const added: Result<TextureId, TextureUploadError> = image === null
			? addTexture(context, texture)
			: addImageTexture(context, image, texture.filter, texture.wrap, texture.mipFilter,
				texture.dataTexels, true, texture.minFilter, texture.wrapV);
		if (!added.ok) { return undone(context, assets, GltfSceneError.TextureRefused); }
		assets.textures.push(added.value);
	}
	for (let i = 0; i < data.materials.length; i++) {
		const material: GltfMaterial = data.materials[i];
		const made: Result<MaterialId, GltfSceneError> =
			madeMaterial(assets, i, setup, material, gltfTextureRoles(material, assets.textures));
		if (!made.ok) { return undone(context, assets, made.error); }
		assets.materials.push(made.value);
	}
	const defaultIndex: int32 = assets.materials.length as int32;
	if (usesDefaultMaterial(data)) {
		const made: Result<MaterialId, GltfSceneError> =
			madeMaterial(assets, DEFAULT_MATERIAL, setup, DEFAULT_SOURCE, NO_ROLES);
		if (!made.ok) { return undone(context, assets, made.error); }
		assets.materials.push(made.value);
	}
	let skinMaterials: Vec<MaterialId | null> = [];
	for (let material = 0; material < assets.materials.length; material++) {
		skinMaterials.push(null);
	}
	for (let i = 0; i < (data.meshes.length as int32); i++) {
		const material: int32 = data.meshMaterials[i];
		const index: int32 = material == DEFAULT_MATERIAL ? defaultIndex : material;
		const skinned: boolean = uses[i].has(MeshUse.Skinned);
		const onlySkinned: boolean = skinned && !uses[i].has(MeshUse.Plain);
		let skinMaterial: MaterialId | null = null;
		let skinMesh: MeshId | null = null;
		let skinShape: SkinShape | null = null;
		if (skinned) {
			const cached = skinMaterials[index];
			if (cached !== null) {
				skinMaterial = cached;
			} else {
				const source: GltfMaterial = material == DEFAULT_MATERIAL
					? DEFAULT_SOURCE : data.materials[material];
				const base = context.materials[assets.materials[index].index];
				const roles: GltfTextureRoles = {
					texture: base.texture, emissive: base.emissiveTexture,
					normal: base.normalTexture,
					metalRough: base.metalRoughTexture, occlusion: base.occlusionTexture,
				};
				const made = madeMaterial(assets, material, setup, source, roles, true);
				if (!made.ok) { return undone(context, assets, made.error); }
				skinMaterials[index] = made.value;
				assets.materials.push(made.value);
				skinMaterial = made.value;
			}
		}
		let primary: MeshData = data.meshes[i];
		let primaryMaterial: MaterialId = assets.materials[index];
		if (onlySkinned) {
			const source = data.skinMeshes[i];
			if (source === null || skinMaterial === null) {
				return undone(context, assets, GltfSceneError.InvalidData);
			}
			primary = source.mesh;
			primaryMaterial = skinMaterial;
		}
		const added: Result<MeshId, MeshUploadError> = addMeshData(context, primary);
		if (!added.ok) { return undone(context, assets, GltfSceneError.MeshRefused); }
		assets.meshes.push(added.value);
		if (onlySkinned) {
			skinMesh = added.value;
		} else if (skinned) {
			const source = data.skinMeshes[i];
			if (source === null) { return undone(context, assets, GltfSceneError.InvalidData); }
			const uploaded = addMeshData(context, source.mesh);
			if (!uploaded.ok) { return undone(context, assets, GltfSceneError.MeshRefused); }
			assets.meshes.push(uploaded.value);
			skinMesh = uploaded.value;
		}
		if (skinMesh !== null) {
			const source = data.skinMeshes[i];
			if (source === null) { return undone(context, assets, GltfSceneError.InvalidData); }
			const shape = SkinShape.of(source.mesh, source.influences);
			if (!shape.ok) { return undone(context, assets, GltfSceneError.InvalidData); }
			skinShape = shape.value;
		}
		assets.bindings.push({
			mesh: added.value, material: primaryMaterial,
			skinMesh: skinMesh, skinMaterial: skinMaterial, skinShape: skinShape,
			skinMorph: null,
		});
	}
	for (const node of data.nodes) {
		if (node.skin === null || node.morph === null) { continue; }
		const first: int32 = data.morphs[node.morph].firstPrimitive;
		if (first < 0 || first >= assets.bindings.length) {
			return undone(context, assets, GltfSceneError.InvalidData);
		}
		if (assets.bindings[first].skinMorph !== null) { continue; }
		const skinned = skinnedMorph(data, node.morph);
		if (!skinned.ok) { return undone(context, assets, skinned.error); }
		assets.bindings[first].skinMorph = skinned.value;
	}
	return Result.ok(assets);
}
