import { RenderState, Face } from "../gpu/state";
import {
	GltfData,
	GltfMaterial,
	validateGltfGraph,
	DEFAULT_MATERIAL,
	NO_TEXTURE_INDEX,
} from "./gltf";
import { GltfWeightTrack, sampleWeights } from "./gltfCurve";
import { MorphData, rebased } from "./morphGeometry";
import {
	DrawContext,
	MeshId,
	DrawRange,
	MaterialId,
	MaterialError,
	MeshUploadError,
	HandleError,
	addMaterial,
	addMeshData,
	addImageTexture,
	addTexture,
	releaseUniforms,
	reserveUniforms,
	writeUniforms,
	requireOpen,
	hasMesh,
	hasMaterial,
	issuedMesh,
	issuedMaterial,
} from "./draw";
import {
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	ProgramKey,
	declares,
	withSkin,
} from "./gpu3d";
import { AppMaterialFamily } from "./appMaterialFamily";
import { GltfLevelPlaces, addLevelNode, levelPlaces } from "./gltfLevelNode";
import { addGltfLight } from "./gltfLightNode";
import { PHYSICAL_MAPS } from "./gltfPhysical";
import type { GltfPhysical } from "./gltfPhysical";
import {
	Material,
	MaterialKind,
	Phase,
	UniformBlock,
	passFor,
	withSegmentTextures,
	withSegments,
	ofKind,
} from "./material";
import { PHYSICAL_PARAMS_LENGTH, PHYSICAL_UNIFORM_SLOT } from "./physicalParams";
import { vec3, identityQuat } from "../math/math3d";
import { SkinPose, bind as bindSkinPose } from "./skinPose";
import { SkinGeometry, SkinShape, bindShape, of } from "./skinGeometry";
import { SkinPalette } from "./skinPalette";
import { MeshData } from "./meshData";
import { TextureData, TextureId, TextureUploadError, NO_TEXTURE } from "./texture";
import { ImageEntry } from "../assets/imageLoad";
import { UniformError } from "./uniformPool";
import {
	Scene3D,
	NodeId3D,
	SceneError,
	Transform3D,
	addGroup,
	addMeshNode,
	addSkinMeshNode,
	addMorphMeshNode,
	addSkinMorphMeshNode,
	MorphNodeError,
	bindSceneMorph,
	setMorphWeights,
	SceneMorph,
	isLive,
	remove,
	setMaterialOf,
	setMeshOf,
	setName,
	setReceiveShadows,
	setVisible,
	NO_NODE_ID,
	liveRow,
} from "./scene";
import { GltfSceneError } from "./gltfScene/error";
import { GltfMeshBinding, GltfNodeBinding } from "./gltfScene/bindings";
import { GltfAssets, releaseHolds } from "./gltfScene/assets";
import { DEFAULT_SOURCE, usesDefaultMaterial, unlitMesh } from "./gltfScene/meshMaterials";
import { isConsistent } from "./gltfScene/documentCheck";
import { kindOf, gltfProgramOf, declaresPbr } from "./gltfScene/programs";
import { GltfMaterialSetup, pbrValuesOf, gltfBlockOf } from "./gltfScene/blocks";

export { GltfSceneError } from "./gltfScene/error";
export { GltfMeshBinding, GltfLightNode, GltfNodeBinding } from "./gltfScene/bindings";
export { GltfPhysicalBlock, GltfAssets, isClosed, closeGltfAssets } from "./gltfScene/assets";
export { gltfProgramOf } from "./gltfScene/programs";
export { GltfMaterialSetup, gltfBlockOf } from "./gltfScene/blocks";

// What physicalMaterial.ms draws a GltfPhysical with.
export interface PhysicalDrawing {
	family: () => AppMaterialFamily;
	// The block of PhysicalParams; `flags` as gpu3d.ms MATERIAL_DOUBLE_SIDED holds them.
	write: (physical: Readonly<GltfPhysical>, flags: float32, out: Span<float32>) => void;
	// One hold on the scene's copy, which a transmitting material reads.
	holdScene: (context: DrawContext) => TextureId | null;
}

export let physicalDrawing: PhysicalDrawing | null = null;

export function drawPhysicalWith(drawing: PhysicalDrawing): void { physicalDrawing = drawing; }

export function physicalDrawingOf(): PhysicalDrawing | null { return physicalDrawing; }

export struct GltfTextureRoles {
	texture: TextureId;
	emissive: TextureId;
	normal: TextureId;
	metalRough: TextureId;
	occlusion: TextureId;
}

export const NO_ROLES: GltfTextureRoles = {
	texture: NO_TEXTURE, emissive: NO_TEXTURE, normal: NO_TEXTURE,
	metalRough: NO_TEXTURE, occlusion: NO_TEXTURE,
};

function textureAt(textures: Readonly<Span<TextureId>>, index: int32): TextureId {
	return index == NO_TEXTURE_INDEX ? NO_TEXTURE : textures[index];
}

export function gltfTextureRoles(
	source: GltfMaterial,
	textures: Readonly<Span<TextureId>>,
): GltfTextureRoles {
	const maps = source.pbrMaps;
	return {
		texture: textureAt(textures, source.texture),
		emissive: textureAt(textures, source.emissiveTexture),
		normal: textureAt(textures, source.normalTexture),
		metalRough: maps === null ? NO_TEXTURE : textureAt(textures, maps.metalRough),
		occlusion: maps === null ? NO_TEXTURE : textureAt(textures, maps.occlusion),
	};
}

// A material from a GltfPhysical, its key's own block in `material` already.
export function physicalMaterial(
	assets: GltfAssets, index: int32, physical: Readonly<GltfPhysical>, material: Material, flags: float32,
): Result<Material, GltfSceneError> {
	const context: DrawContext = assets.context;
	const drawing = physicalDrawing;
	if (drawing === null) { return Result.err(GltfSceneError.PhysicalOff); }
	let textures: Vec<TextureId> = [];
	for (let map = 0; map < PHYSICAL_MAPS; map++) {
		textures.push(assets.textures[map < physical.maps.length ? physical.maps[map].texture : physical.white]);
	}
	const base: TextureId = textures[0];
	textures.shift();
	let shown: Material = { ...material, texture: base };
	if (physical.transmits) {
		const behind = drawing.holdScene(context);
		if (behind === null) { return Result.err(GltfSceneError.TextureRefused); }
		assets.textures.push(behind);
		textures[PHYSICAL_MAPS - 2] = behind;
		shown = { ...shown, phase: Phase.Alpha, layer: -1 };
	}
	const reserved = reserveUniforms(context, PHYSICAL_UNIFORM_SLOT, PHYSICAL_PARAMS_LENGTH);
	if (!reserved.ok) { return Result.err(GltfSceneError.UniformsFull); }
	assets.physical.push({ material: index, flags: flags, block: reserved.value });
	let values: Vec<float32> = new Array(PHYSICAL_PARAMS_LENGTH);
	drawing.write(physical, flags, values);
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	return Result.ok(shown.withSegments(drawing.family(), reserved.value).withSegmentTextures(textures));
}

// `index` is the material's place in the document's, DEFAULT_MATERIAL for none.
export function madeMaterial(
	assets: GltfAssets,
	index: int32,
	setup: GltfMaterialSetup,
	source: GltfMaterial,
	roles: GltfTextureRoles,
	skinned: boolean = false,
): Result<MaterialId, GltfSceneError> {
	const context: DrawContext = assets.context;
	let program: ProgramKey = gltfProgramOf(source, (setup.receiveShadows ?? true));
	if (skinned) { program = program.withSkin(); }
	const doubleSided: boolean = source.doubleSided;
	const values: Vec<float32> = gltfBlockOf(setup, source, program);
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { return Result.err(GltfSceneError.UniformsFull); }
	const written: Result<int32, UniformError> = writeUniforms(context, reserved.value, values);
	if (!written.ok) { unreachable; }
	const sided: RenderState = doubleSided || source.lines ? { ...setup.pass, culling: Face.None } : setup.pass;
	const kind: MaterialKind = kindOf(source.alphaMode);
	const pass: RenderState = passFor(kind, sided);
	let material: Material = {
		...Material.ofKind(program.program, kind),
		program: program,
		pass: pass,
		texture: roles.texture,
		emissiveTexture: roles.emissive,
		normalTexture: roles.normal,
		metalRoughTexture: roles.metalRough,
		occlusionTexture: roles.occlusion,
		uniforms: reserved.value,
	};
	const physical = source.physical;
	if (physical !== null) {
		const shaded = physicalMaterial(assets, index, physical, material, values[MATERIAL_DOUBLE_SIDED]);
		if (!shaded.ok) {
			if (!releaseUniforms(context, reserved.value).ok) { unreachable; }
			return Result.err(shaded.error);
		}
		material = shaded.value;
	}
	const added: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (!added.ok) {
		const released: Result<int32, UniformError> = releaseUniforms(context, reserved.value);
		if (!released.ok) { unreachable; }
		return Result.err(GltfSceneError.MaterialRefused);
	}
	return Result.ok(added.value);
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
	let usage: Vec<int32> = [];
	for (let mesh = 0; mesh < data.meshes.length; mesh++) { usage.push(0); }
	let hasSkin: boolean = false;
	for (const node of data.nodes) {
		if (node.skin === null) {
			if (node.mesh >= 0 && node.mesh < usage.length) { usage[node.mesh] |= 1; }
			continue;
		}
		hasSkin = true;
		for (const mesh of node.skinMeshes) {
			if (mesh < 0 || mesh >= usage.length || mesh >= data.skinMeshes.length) {
				return Result.err(GltfSceneError.InvalidData);
			}
			if (data.skinMeshes[mesh] === null) { return Result.err(GltfSceneError.InvalidData); }
			usage[mesh] |= 2;
		}
	}
	if (hasSkin && !validateGltfGraph(data).ok) { return Result.err(GltfSceneError.InvalidData); }
	for (let mesh = 0; mesh < usage.length; mesh++) {
		if ((usage[mesh] & 2) == 0) { continue; }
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
		if (material.physical !== null && physicalDrawing === null) { return Result.err(GltfSceneError.PhysicalOff); }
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
		let skinMaterial: MaterialId | null = null;
		let skinMesh: MeshId | null = null;
		let skinShape: SkinShape | null = null;
		if ((usage[i] & 2) != 0) {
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
		if (usage[i] == 2) {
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
		if (usage[i] == 2) {
			skinMesh = added.value;
		} else if ((usage[i] & 2) != 0) {
			const source = data.skinMeshes[i];
			if (source === null) { return undone(context, assets, GltfSceneError.InvalidData); }
			const uploaded = addMeshData(context, source.mesh);
			if (!uploaded.ok) { return undone(context, assets, GltfSceneError.MeshRefused); }
			assets.meshes.push(uploaded.value);
			skinMesh = uploaded.value;
		}
		if (skinMesh !== null) {
			const skinned = data.skinMeshes[i];
			if (skinned === null) { return undone(context, assets, GltfSceneError.InvalidData); }
			const shape = SkinShape.of(skinned.mesh, skinned.influences);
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

function transformOf(data: GltfData, index: int32): Transform3D {
	return {
		position: data.nodes[index].local.position,
		rotation: data.nodes[index].local.rotation,
		scale: data.nodes[index].local.scale,
	};
}

export function addGltfNodes(
	scene: Scene3D,
	parent: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
): Result<int32, GltfSceneError> {
	const added = try addGltfBoundNodes(scene, parent, data, bindings);
	return Result.ok(added.count);
}

function failedGltfNodes(
	scene: Scene3D,
	data: GltfData,
	mapped: GltfNodeBinding,
	error: GltfSceneError,
): Result<GltfNodeBinding, GltfSceneError> {
	for (const root of data.sceneRoots) {
		if (root >= 0 && root < mapped.nodes.length && isLive(scene, mapped.nodes[root])) {
			remove(scene, mapped.nodes[root]);
		}
	}
	return Result.err(error);
}

export function attachGltfSkins(
	scene: Scene3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	mapped: GltfNodeBinding,
	morphs: Span<SceneMorph | null>,
): Result<int32, GltfSceneError> {
	let addedCount: int32 = 0;
	for (let node = 0; node < data.nodes.length; node++) {
		const skinIndex = data.nodes[node].skin;
		if (skinIndex === null || !isLive(scene, mapped.nodes[node])) { continue; }
		const sourceSkin = data.skins[skinIndex];
		let palettes: Vec<SkinPalette> = [];
		for (const mesh of data.nodes[node].skinMeshes) {
			const source = data.skinMeshes[mesh];
			if (source === null) { return Result.err(GltfSceneError.InvalidData); }
			for (const part of source.partition.parts) { palettes.push(part.palette); }
		}
		const pose = SkinPose.bindSkinPose(scene, sourceSkin.joints, mapped.nodes,
			sourceSkin.inverseBindMatrices, palettes);
		if (!pose.ok) { return Result.err(GltfSceneError.SceneRefused); }
		let palette: int32 = 0;
		for (const mesh of data.nodes[node].skinMeshes) {
			const source = data.skinMeshes[mesh];
			const skinMesh = bindings[mesh].skinMesh;
			const skinMaterial = bindings[mesh].skinMaterial;
			if (source === null || skinMesh === null || skinMaterial === null) {
				return Result.err(GltfSceneError.BadMeshBinding);
			}
			let shape = bindings[mesh].skinShape;
			if (shape === null) {
				const built = SkinShape.of(source.mesh, source.influences);
				if (!built.ok) { return Result.err(GltfSceneError.SceneRefused); }
				shape = built.value;
			}
			const geometry = SkinGeometry.bindShape(shape, pose.value);
			if (!geometry.ok) { return Result.err(GltfSceneError.SceneRefused); }
			let base: int32 = 0;
			for (const part of source.partition.parts) {
				const count: int32 = part.triangles.length as int32 * 3;
				const range: DrawRange = { base: base, count: count };
				const local: Transform3D = {
					position: vec3(0, 0, 0), rotation: identityQuat(), scale: vec3(1, 1, 1),
				};
				const morph = morphs[node];
				if (morph === null) {
					const added = addSkinMeshNode(scene, mapped.nodes[node], local,
						skinMesh, skinMaterial, geometry.value, palette, range);
					if (!added.ok) { return Result.err(GltfSceneError.SceneRefused); }
					if (unlitMesh(data, mesh)) { setReceiveShadows(scene, added.value, false); }
				} else {
					const morphed = data.nodes[node].morph;
					const added = addSkinMorphMeshNode(scene, mapped.nodes[node], local,
						skinMesh, skinMaterial, geometry.value, palette, range, morph,
						mesh - (morphed === null ? 0 : data.morphs[morphed].firstPrimitive));
					if (!added.ok) { return Result.err(GltfSceneError.SceneRefused); }
					if (unlitMesh(data, mesh)) { setReceiveShadows(scene, added.value, false); }
				}
				addedCount++;
				palette++;
				base += count;
			}
		}
	}
	return Result.ok(addedCount);
}

// The document's morph over the skinned layout of its primitives.
export function skinnedMorph(data: GltfData, morph: int32): Result<MorphData, GltfSceneError> {
	const first: int32 = data.morphs[morph].firstPrimitive;
	const count: int32 = data.morphs[morph].data.primitives.length as int32;
	let bases: Vec<MeshData> = [];
	for (let mesh = first; mesh < first + count; mesh++) {
		const source = data.skinMeshes[mesh];
		if (source === null) { return Result.err(GltfSceneError.InvalidData); }
		bases.push(source.mesh);
	}
	const skinned = data.morphs[morph].data.rebased(bases);
	return skinned.ok ? Result.ok(skinned.value) : Result.err(GltfSceneError.MorphRefused);
}

export function addGltfBoundNodes(
	scene: Scene3D,
	parent: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
): Result<GltfNodeBinding, GltfSceneError> {
	const _under: int32 = scene.liveRow(parent, "addGltfNodes");
	const context: DrawContext = scene.context;
	context.requireOpen("addGltfNodes");
	if ((bindings.length as int32) != (data.meshes.length as int32)) {
		return Result.err(GltfSceneError.BadMeshBinding);
	}
	for (const binding of bindings) {
		const skinMesh = binding.skinMesh;
		const skinMaterial = binding.skinMaterial;
		if ((skinMesh === null) != (skinMaterial === null)) {
			return Result.err(GltfSceneError.BadMeshBinding);
		}
		if (skinMesh !== null && skinMaterial !== null
			&& (!context.hasMesh(skinMesh) || !context.hasMaterial(skinMaterial))) {
			return Result.err(GltfSceneError.BadMeshBinding);
		}
		if (!context.hasMesh(binding.mesh) || !context.hasMaterial(binding.material)) {
			const issued: boolean =
				context.issuedMesh(binding.mesh) && context.issuedMaterial(binding.material);
			return Result.err(
				issued ? GltfSceneError.BadMeshBinding : GltfSceneError.ForeignMeshBinding,
			);
		}
	}
	const valid = validateGltfGraph(data);
	if (!valid.ok) { return Result.err(GltfSceneError.InvalidData); }
	let owners: Vec<int32> = [];
	let primitives: Vec<int32> = [];
	let morphs: Vec<SceneMorph | null> = [];
	for (let index = 0; index < data.nodes.length; index++) {
		owners.push(-1);
		primitives.push(0);
		morphs.push(null);
	}
	for (let index = 0; index < data.nodes.length; index++) {
		const morph = data.nodes[index].morph;
		if (morph === null) { continue; }
		const first: int32 = data.morphs[morph].firstPrimitive;
		const count: int32 = data.morphs[morph].data.primitives.length as int32;
		if (first < 0 || count < 1 || first > (data.meshes.length as int32) - count) {
			return Result.err(GltfSceneError.InvalidData);
		}
		let morphData: Readonly<MorphData> = data.morphs[morph].data;
		if (data.nodes[index].skin !== null) {
			const skinMeshes = data.nodes[index].skinMeshes;
			if ((skinMeshes.length as int32) != count) {
				return Result.err(GltfSceneError.InvalidData);
			}
			for (let primitive = 0; primitive < count; primitive++) {
				if (skinMeshes[primitive] != first + primitive) {
					return Result.err(GltfSceneError.InvalidData);
				}
			}
			morphData = bindings[first].skinMorph ?? try skinnedMorph(data, morph);
		}
		const bound = bindSceneMorph(morphData, data.nodes[index].weights);
		if (!bound.ok) { return Result.err(GltfSceneError.MorphRefused); }
		morphs[index] = bound.value;
		if (data.nodes[index].skin !== null) { continue; }
		const own: int32 = data.nodes[index].mesh;
		if (own >= 0) {
			if (own < first || own >= first + count) {
				return Result.err(GltfSceneError.InvalidData);
			}
			owners[index] = index;
			primitives[index] = own - first;
			continue;
		}
		for (const child of data.nodes[index].children) {
			const mesh: int32 = data.nodes[child].mesh;
			if (data.nodes[child].morph === null && mesh >= first && mesh < first + count) {
				owners[child] = index;
				primitives[child] = mesh - first;
			}
		}
	}
	let nodes: Vec<int32> = [];
	let parents: Vec<NodeId3D> = [];
	for (let i = (data.sceneRoots.length as int32) - 1; i >= 0; i--) {
		nodes.push(data.sceneRoots[i]);
		parents.push(parent);
	}
	const places: GltfLevelPlaces = levelPlaces(data);
	let mapped: GltfNodeBinding = { nodes: [], count: 0, morphs: [], lights: [] };
	for (let index = 0; index < data.nodes.length; index++) { mapped.nodes.push(NO_NODE_ID); }
	while ((nodes.length as int32) > 0) {
		const last: int32 = (nodes.length as int32) - 1;
		const index: int32 = nodes[last];
		const under: NodeId3D = parents[last];
		nodes.pop();
		parents.pop();
		let id: NodeId3D = NO_NODE_ID;
		const mesh: int32 = data.nodes[index].mesh;
		if (mesh < 0) {
			id = addGroup(scene, under, transformOf(data, index));
		} else if (owners[index] >= 0) {
			const owner = morphs[owners[index]];
			if (owner === null) {
				return failedGltfNodes(scene, data, mapped, GltfSceneError.MeshRefused);
			}
			const added: Result<NodeId3D, MorphNodeError> = addMorphMeshNode(
				scene, under, transformOf(data, index),
				bindings[mesh].mesh, bindings[mesh].material, owner, primitives[index],
			);
			if (!added.ok) {
				return failedGltfNodes(scene, data, mapped, GltfSceneError.SceneRefused);
			}
			id = added.value;
		} else {
			const added: Result<NodeId3D, SceneError> = places.finest[index] >= 0
				? addLevelNode(scene, under, transformOf(data, index), bindings[mesh].mesh,
					bindings[mesh].material, data, places, index)
				: addMeshNode(scene, under, transformOf(data, index), bindings[mesh].mesh,
					bindings[mesh].material);
			if (!added.ok) {
				return failedGltfNodes(scene, data, mapped, GltfSceneError.SceneRefused);
			}
			id = added.value;
		}
		if (mesh >= 0 && unlitMesh(data, mesh)) { setReceiveShadows(scene, id, false); }
		setName(scene, id, data.nodes[index].name);
		mapped.nodes[index] = id;
		mapped.count++;
		if (data.nodes[index].hidden) { setVisible(scene, id, false); }
		const light = data.nodes[index].light;
		if (light !== null) {
			mapped.lights.push({ light: light.index, node: addGltfLight(scene, id, light) });
			mapped.count++;
		}
		const childCount: int32 = data.nodes[index].children.length as int32;
		for (let i = childCount - 1; i >= 0; i--) {
			nodes.push(data.nodes[index].children[i]);
			parents.push(id);
		}
	}
	const attached = attachGltfSkins(scene, data, bindings, mapped, morphs);
	if (!attached.ok) { return failedGltfNodes(scene, data, mapped, attached.error); }
	mapped.count += attached.value;
	mapped.morphs = move morphs;
	return Result.ok(move mapped);
}

// KHR_materials_variants: every node the variant changes shows its material, and every other its own;
// `variant` null shows the document as it loaded. How many nodes changed what they show.
export function showGltfVariant(
	scene: Scene3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	mapped: GltfNodeBinding,
	variant: string | null,
): Result<int32, GltfSceneError> {
	if (bindings.length != data.meshes.length || mapped.nodes.length != data.nodes.length) {
		return Result.err(GltfSceneError.BadMeshBinding);
	}
	let changed: int32 = 0;
	for (let index = 0; index < data.nodes.length; index++) {
		const node: NodeId3D = mapped.nodes[index];
		if (data.nodes[index].variants.length == 0 || !isLive(scene, node)) { continue; }
		let mesh: int32 = data.nodes[index].mesh;
		for (const shown of data.nodes[index].variants) {
			if (shown.variant == variant) { mesh = shown.mesh; }
		}
		if (mesh < 0 || mesh >= bindings.length) { return Result.err(GltfSceneError.InvalidData); }
		if (!setMeshOf(scene, node, bindings[mesh].mesh).ok ||
			!setMaterialOf(scene, node, bindings[mesh].material).ok) {
			return Result.err(GltfSceneError.SceneRefused);
		}
		setReceiveShadows(scene, node, !unlitMesh(data, mesh));
		changed++;
	}
	return Result.ok(changed);
}

export enum GltfMorphPoseError {
	Target,
	DuplicateTrack,
	Curve,
	Publish,
}

// Weights tracks of one clip over the nodes `addGltfBoundNodes` made, the morph twin of
// gltfPose.ms' GltfPose: a sample publishes each track's node once, however many primitives it has.
export interface GltfMorphPose {
	morphs: Vec<SceneMorph | null>;
	tracks: Vec<GltfWeightTrack>;
}

export function bindMorphPose(
	this typeof GltfMorphPose,
	morphs: Span<SceneMorph | null>,
	tracks: Readonly<Span<GltfWeightTrack>>,
): Result<GltfMorphPose, GltfMorphPoseError> {
	let pose: GltfMorphPose = { morphs: [], tracks: [] };
	for (const morph of morphs) { pose.morphs.push(morph); }
	for (let i = 0; i < tracks.length; i++) {
		const source: int32 = tracks[i].sourceNode;
		if (source < 0 || source >= (morphs.length as int32)) {
			return Result.err(GltfMorphPoseError.Target);
		}
		const morph = morphs[source];
		if (morph === null || morph.geometry.data.targetCount != tracks[i].curve.targetCount) {
			return Result.err(GltfMorphPoseError.Target);
		}
		for (let previous = 0; previous < i; previous++) {
			if (tracks[previous].sourceNode == source) {
				return Result.err(GltfMorphPoseError.DuplicateTrack);
			}
		}
		pose.tracks.push({ sourceNode: source, curve: tracks[i].curve });
	}
	return Result.ok(pose);
}

export function sampleMorphPose(
	this pose: GltfMorphPose, seconds: float64,
): Result<int32, GltfMorphPoseError> {
	for (let i = 0; i < pose.tracks.length; i++) {
		const morph = pose.morphs[pose.tracks[i].sourceNode];
		if (morph === null) { return Result.err(GltfMorphPoseError.Target); }
		const weights = pose.tracks[i].curve.sampleWeights(seconds);
		if (!weights.ok) { return Result.err(GltfMorphPoseError.Curve); }
		if (!setMorphWeights(morph, weights.value).ok) {
			return Result.err(GltfMorphPoseError.Publish);
		}
	}
	return Result.ok(pose.tracks.length as int32);
}
