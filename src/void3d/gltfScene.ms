import { RenderState, Face } from "../gpu/state";
import { PassState, passState } from "../gpu/door";
import {
	GltfData, GltfMaterial, GltfAlphaMode, validateGltfGraph, DEFAULT_MATERIAL, NO_TEXTURE_INDEX,
	GltfPbr, GltfTextureTransform, IDENTITY_TEXTURE_TRANSFORM,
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
	releaseMaterial,
	releaseMesh,
	releaseTexture,
	releaseUniforms,
	reserveUniforms,
	writeUniforms,
} from "./draw";
import {
	Program,
	LINE_COLOR,
	LINE_LENGTH_SCALE,
	LINE_UNIFORM_LENGTH,
	LINE_WIDTH,
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	MATERIAL_SOLID,
	ProgramKey,
	EMISSIVE_COLOR,
	EMISSIVE_STRENGTH,
	EMISSIVE_LENGTH,
	MOVING_LENGTH,
	MOVING_UV_MATRIX,
	MOVING_UV_OFFSET,
	MOVING_BACK_UV_MATRIX,
	PBR_VALUES,
	PBR_OCCLUSION_STRENGTH,
	PBR_MATERIAL_UNIFORM_LENGTH,
	PBR_UV_MATRIX,
	PBR_UV_OFFSET,
	declares,
	emissiveBase,
	movingBase,
	withEmissive,
	withNormalMap,
	withOcclusionUvB,
	withPbr,
	withPbrMaps,
	withUvTransform,
	withSkin,
} from "./gpu3d";
import { AppMaterialFamily } from "./appMaterialFamily";
import { GltfLevelPlaces, addLevelNode, levelPlaces } from "./gltfLevelNode";
import { addGltfLight } from "./gltfLightNode";
import { MAP_ROLES, NO_MAP, PHYSICAL_MAPS } from "./gltfPhysical";
import type { GltfPhysical } from "./gltfPhysical";
import {
	Material, MaterialKind, Phase, UniformBlock, passFor, pbrBlock, withSegmentTextures, withSegments,
} from "./material";
import { PHYSICAL_PARAMS_LENGTH, PHYSICAL_UNIFORM_SLOT } from "./physicalParams";
import { PbrProperties } from "./pbrResponse";
import { vec3, identityQuat, linearToSrgb } from "../math/math3d";
import { SkinPose, bind as bindSkinPose } from "./skinPose";
import { SkinGeometry, SkinShape, bindShape, of } from "./skinGeometry";
import { SkinPalette } from "./skinPalette";
import { MeshData } from "./meshData";
import { sinf, cosf } from "../math/mat4";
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
} from "./scene";

export enum GltfSceneError {
	InvalidData,
	BadMeshBinding,
	ForeignMeshBinding,
	SceneRefused,
	BadSetup,
	TextureRefused,
	UniformsFull,
	MaterialRefused,
	MeshRefused,
	UndeclaredProgram,
	MorphRefused,
	PbrFeatureRefused,
	PbrValueRefused,
	// The document was read for usePhysicalMaterials (physicalMaterial.ms), and this program never
	// called it.
	PhysicalOff,
}

// What physicalMaterial.ms draws a GltfPhysical with.
export interface PhysicalDrawing {
	family: () => AppMaterialFamily;
	// The block of PhysicalParams; `flags` as gpu3d.ms MATERIAL_DOUBLE_SIDED holds them.
	write: (physical: Readonly<GltfPhysical>, flags: float32, out: Span<float32>) => void;
	// One hold on the scene's copy, which a transmitting material reads.
	holdScene: (context: DrawContext) => TextureId | null;
}

let physicalDrawing: PhysicalDrawing | null = null;

export function drawPhysicalWith(drawing: PhysicalDrawing): void { physicalDrawing = drawing; }

export function physicalDrawingOf(): PhysicalDrawing | null { return physicalDrawing; }

export struct GltfMeshBinding {
	skinMesh: MeshId | null;
	skinMaterial: MaterialId | null;
	// The skin mesh's bind shape, shared by every instance; without it each builds its own.
	skinShape: SkinShape | null;
	// The morph whose first primitive this is, over the skin meshes of its primitives: one for every
	// instance, so that they draw the targets of one mesh.
	skinMorph: Readonly<MorphData> | null;
	mesh: MeshId;
	material: MaterialId;
}

// The scene light standing for `light` of the document, one a glTF node that has it.
export struct GltfLightNode {
	light: int32;
	node: NodeId3D;
}

// `morphs[i]` is glTF node i's shared morph state when its mesh has morph targets, else null.
export struct GltfNodeBinding {
	nodes: Vec<NodeId3D>;
	count: int32;
	morphs: Vec<SceneMorph | null>;
	lights: Vec<GltfLightNode>;
}

// The block a GltfPhysical is drawn from, `material` its place in the document's.
export struct GltfPhysicalBlock {
	material: int32;
	flags: float32;
	block: UniformBlock;
}

// `block` is the lit block every material starts from, a preset's floats included (RAMP_LEVELS);
// `pass` gives culling, depth test and colour mask, the material's kind its blend and depth write;
export interface GltfMaterialSetup {
	pass: RenderState;
	block: Vec<float32>;
	receiveShadows?: boolean;
}

// Every id is held once, until closeGltfAssets.
export interface GltfAssets {
	readonly context: DrawContext;
	bindings: Vec<GltfMeshBinding>;
	meshes: Vec<MeshId>;
	materials: Vec<MaterialId>;
	textures: Vec<TextureId>;
	physical: Vec<GltfPhysicalBlock>;
	closed: boolean;
}

function usesDefaultMaterial(data: GltfData): boolean {
	for (const material of data.meshMaterials) {
		if (material == DEFAULT_MATERIAL) { return true; }
	}
	return false;
}

function isTexturedAt(data: GltfData, mesh: int32): boolean {
	const material: int32 = data.meshMaterials[mesh];
	if (material == DEFAULT_MATERIAL) { return false; }
	const source: Readonly<GltfMaterial> = data.materials[material];
	return source.texture != NO_TEXTURE_INDEX || source.lines || source.physical !== null;
}

function isNormalMappedAt(data: GltfData, mesh: int32): boolean {
	const material: int32 = data.meshMaterials[mesh];
	if (material == DEFAULT_MATERIAL) { return false; }
	const source: Readonly<GltfMaterial> = data.materials[material];
	return source.normalTexture != NO_TEXTURE_INDEX || source.physical !== null;
}

function readsUvBAt(data: GltfData, mesh: int32): boolean {
	const material: int32 = data.meshMaterials[mesh];
	if (material == DEFAULT_MATERIAL) { return false; }
	const maps = data.materials[material].pbrMaps;
	return data.materials[material].physical !== null || (maps !== null && maps.occlusionUvB);
}

function namesItsMaps(physical: Readonly<GltfPhysical>, textureCount: int32): boolean {
	const room: int32 = physical.transmits ? PHYSICAL_MAPS - 1 : PHYSICAL_MAPS;
	if (physical.maps.length > room || physical.roles.length != MAP_ROLES ||
		physical.white < 0 || physical.white >= textureCount) {
		return false;
	}
	for (const map of physical.maps) { if (map.texture < 0 || map.texture >= textureCount) { return false; } }
	for (const at of physical.roles) { if (at < NO_MAP || at >= physical.maps.length) { return false; } }
	return true;
}

function hasTextureOrNone(texture: int32, textureCount: int32): boolean {
	return texture >= NO_TEXTURE_INDEX && texture < textureCount;
}

function isConsistent(data: GltfData): boolean {
	const meshCount: int32 = data.meshes.length as int32;
	const materialCount: int32 = data.materials.length as int32;
	const textureCount: int32 = data.textures.length as int32;
	if ((data.meshMaterials.length as int32) != meshCount) { return false; }
	for (const material of data.materials) {
		const physical = material.physical;
		if (physical !== null && !namesItsMaps(physical, textureCount)) { return false; }
		if (!hasTextureOrNone(material.texture, textureCount)
			|| !hasTextureOrNone(material.emissiveTexture, textureCount)) {
			return false;
		}
		if (!hasTextureOrNone(material.normalTexture, textureCount)) { return false; }
		const maps: boolean = material.emissiveTexture != NO_TEXTURE_INDEX
			|| material.normalTexture != NO_TEXTURE_INDEX;
		if (maps && material.texture == NO_TEXTURE_INDEX) { return false; }
		const packed = material.pbrMaps;
		if (packed !== null) {
			if (material.pbr === null || material.texture == NO_TEXTURE_INDEX) { return false; }
			if (packed.metalRough == NO_TEXTURE_INDEX || packed.occlusion == NO_TEXTURE_INDEX
				|| !hasTextureOrNone(packed.metalRough, textureCount)
				|| !hasTextureOrNone(packed.occlusion, textureCount)) {
				return false;
			}
		}
	}
	for (let i = 0; i < meshCount; i++) {
		const material: int32 = data.meshMaterials[i];
		if (material < DEFAULT_MATERIAL || material >= materialCount) { return false; }
		if (isTexturedAt(data, i) != data.meshes[i].hasUvs) { return false; }
		if (isNormalMappedAt(data, i) != data.meshes[i].hasTangents) { return false; }
		if (readsUvBAt(data, i) != data.meshes[i].hasUvB) { return false; }
	}
	return true;
}

const DEFAULT_SOURCE: GltfMaterial = {
	texture: NO_TEXTURE_INDEX, doubleSided: false, alphaMode: GltfAlphaMode.Opaque, alphaKill: 0.0,
	emissiveTexture: NO_TEXTURE_INDEX, emissive: vec3(0.0, 0.0, 0.0), emissiveStrength: 1.0,
	normalTexture: NO_TEXTURE_INDEX, uvTransform: IDENTITY_TEXTURE_TRANSFORM, unlit: false,
};

function kindOf(mode: GltfAlphaMode): MaterialKind {
	return match (mode) {
		GltfAlphaMode.Opaque => MaterialKind.Opaque,
		GltfAlphaMode.Mask => MaterialKind.AlphaKill,
		GltfAlphaMode.Blend => MaterialKind.Alpha,
	};
}

// The key a material draws with: a textured one when it names a base texture, and M37's emissive
// and normal-map keys when it emits or has a normal map. A kind or feature pair the build
// declares no program for is refused by addGltfAssets before anything is made
// (UndeclaredProgram).
export function gltfProgramOf(source: GltfMaterial, receiveShadows: boolean = true): ProgramKey {
	if (source.lines) { return Material.ofKind(Program.Line, kindOf(source.alphaMode)).program; }
	if (source.physical !== null) {
		const surface: ProgramKey = Material.ofKind(Program.LitTextured, kindOf(source.alphaMode)).program;
		const shown: ProgramKey = receiveShadows ? surface : { ...surface, shadowed: false };
		return shown.withPbr().withPbrMaps().withOcclusionUvB().withNormalMap();
	}
	if (source.unlit) {
		const unlit: ProgramKey = Material.ofKind(Program.UnlitTextured, kindOf(source.alphaMode)).program;
		const moved: ProgramKey = source.uvTransform != IDENTITY_TEXTURE_TRANSFORM ? unlit.withUvTransform() : unlit;
		return receiveShadows ? moved.withShadowed() : moved;
	}
	const lit: Program =
		source.texture != NO_TEXTURE_INDEX ? Program.LitTextured : Program.Lit;
	const received: ProgramKey = Material.ofKind(lit, kindOf(source.alphaMode)).program;
	const plain: ProgramKey = receiveShadows ? received : { ...received, shadowed: false };
	const pbrKey: ProgramKey = source.pbr !== null ? plain.withPbr() : plain;
	const maps = source.pbrMaps;
	const key: ProgramKey =
		source.pbr !== null && maps !== null && lit == Program.LitTextured
		? (maps.occlusionUvB ? pbrKey.withPbrMaps().withOcclusionUvB() : pbrKey.withPbrMaps())
		: pbrKey;
	const emitting: ProgramKey =
		source.emissiveTexture != NO_TEXTURE_INDEX ? key.withEmissive() : key;
	const mapped: ProgramKey =
		source.normalTexture != NO_TEXTURE_INDEX ? emitting.withNormalMap() : emitting;
	const moving: boolean = source.uvTransform != IDENTITY_TEXTURE_TRANSFORM && !mapped.pbr;
	return moving ? mapped.withUvTransform() : mapped;
}

// KHR_texture_transform as a UV transform's matrix and offset: translation, rotation, scale,
// with the rotation negated as Bevy's texture_transform_to_affine2 (bevy_gltf
// loader/gltf_ext/texture.rs:59-65) and three.js' Texture.rotation apply it.
function writeUvTransform(
	ref values: Vec<float32>,
	matrixAt: int32,
	offsetAt: int32,
	transform: GltfTextureTransform,
): void {
	const c: float32 = cosf(transform.rotation);
	const s: float32 = sinf(transform.rotation);
	values[matrixAt] = transform.scaleU * c;
	values[matrixAt + 1] = -transform.scaleU * s;
	values[matrixAt + 2] = transform.scaleV * s;
	values[matrixAt + 3] = transform.scaleV * c;
	values[offsetAt] = transform.offsetU;
	values[offsetAt + 1] = transform.offsetV;
}

function pbrValuesOf(
	source: GltfMaterial,
	program: ProgramKey,
): Result<Vec<float32>, GltfSceneError> {
	// A GltfPhysical has its factors in its own block, and this one is only the key's.
	const pbr: GltfPbr | null = source.physical === null ? source.pbr : { metallic: 1.0, roughness: 1.0 };
	if (pbr === null) { return Result.err(GltfSceneError.PbrValueRefused); }
	const properties = PbrProperties.gltfMap(pbr.metallic, pbr.roughness);
	if (!properties.ok) { return Result.err(GltfSceneError.PbrValueRefused); }
	const block = pbrBlock(program, properties.value);
	if (!block.ok) { return Result.err(GltfSceneError.PbrValueRefused); }
	return Result.ok(block.value);
}

function declaresPbr(key: ProgramKey): boolean {
	return declares(key) && declares({ ...key, shadowed: false });
}

// The material's block: the setup's floats with the double-sided flag and alpha kill written
// over them, a pbr key's factors after them, and an emissive key's colour and strength after
// those at emissiveBase.
export function gltfBlockOf(
	setup: GltfMaterialSetup,
	source: GltfMaterial,
	program: ProgramKey,
): Vec<float32> {
	let values: Vec<float32> = [];
	if (source.lines) {
		values = new Array(LINE_UNIFORM_LENGTH);
		values[LINE_WIDTH] = 1.0;
		values[LINE_LENGTH_SCALE] = 1.0;
		for (let i = 0; i < 4; i++) { values[LINE_COLOR + i] = 1.0; }
		return values;
	}
	for (const value of setup.block) { values.push(value); }
	const sides: float32 = source.doubleSided ? 1.0 : 0.0;
	values[MATERIAL_DOUBLE_SIDED] =
		source.alphaMode == GltfAlphaMode.Blend ? sides : sides + MATERIAL_SOLID;
	values[MATERIAL_ALPHA_KILL] = source.alphaKill;
	if (program.pbr) {
		const held = pbrValuesOf(source, program);
		if (!held.ok) { unreachable; }
		for (let i = PBR_VALUES; i < PBR_MATERIAL_UNIFORM_LENGTH; i++) {
			values.push(held.value[i]);
		}
		const maps = source.pbrMaps;
		if (program.pbrMaps && maps !== null) {
			values[PBR_OCCLUSION_STRENGTH] = maps.occlusionStrength;
		}
		writeUvTransform(values, PBR_UV_MATRIX, PBR_UV_OFFSET, source.uvTransform);
	}
	if (program.uvTransform) {
		const at: int32 = movingBase(program);
		if ((values.length as int32) != at) { unreachable; }
		for (let i = 0; i < MOVING_LENGTH; i++) { values.push(0.0); }
		writeUvTransform(values, at + MOVING_UV_MATRIX, at + MOVING_UV_OFFSET, source.uvTransform);
		values[at + MOVING_BACK_UV_MATRIX] = 1.0;
		values[at + MOVING_BACK_UV_MATRIX + 3] = 1.0;
	}
	if (program.emissive) {
		if ((values.length as int32) != emissiveBase(program)) { unreachable; }
		for (let i = 0; i < EMISSIVE_LENGTH; i++) { values.push(0.0); }
		const at: int32 = emissiveBase(program) + EMISSIVE_COLOR;
		values[at] = linearToSrgb(source.emissive.x);
		values[at + 1] = linearToSrgb(source.emissive.y);
		values[at + 2] = linearToSrgb(source.emissive.z);
		values[emissiveBase(program) + EMISSIVE_STRENGTH] = source.emissiveStrength;
	}
	return values;
}

export struct GltfTextureRoles {
	texture: TextureId;
	emissive: TextureId;
	normal: TextureId;
	metalRough: TextureId;
	occlusion: TextureId;
}

const NO_ROLES: GltfTextureRoles = {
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
function physicalMaterial(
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
function madeMaterial(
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

function releaseHolds(assets: GltfAssets): Result<void, HandleError> {
	const context: DrawContext = assets.context;
	for (const mesh of assets.meshes) {
		const _meshLeft: int32 = try releaseMesh(context, mesh);
	}
	for (const material of assets.materials) {
		const _materialLeft: int32 = try releaseMaterial(context, material);
	}
	for (const shaded of assets.physical) {
		if (!releaseUniforms(context, shaded.block).ok) { unreachable; }
	}
	for (const texture of assets.textures) {
		const _textureLeft: int32 = try releaseTexture(context, texture);
	}
	return Result.ok(null);
}

export function closeGltfAssets(assets: GltfAssets): void {
	if (assets.closed) { stopOnClosed("closeGltfAssets"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeGltfAssets with a pass open; endPass ends it");
		unreachable;
	}
	const released: Result<void, HandleError> = releaseHolds(assets);
	if (!released.ok) {
		console.log(`void3d: closeGltfAssets found a hold ${released.error.toString()}`);
		unreachable;
	}
	while ((assets.bindings.length as int32) > 0) { assets.bindings.pop(); }
	while ((assets.meshes.length as int32) > 0) { assets.meshes.pop(); }
	while ((assets.materials.length as int32) > 0) { assets.materials.pop(); }
	while ((assets.textures.length as int32) > 0) { assets.textures.pop(); }
	while ((assets.physical.length as int32) > 0) { assets.physical.pop(); }
	assets.closed = true;
}

export function isClosed(this assets: GltfAssets): boolean {
	return assets.closed;
}

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on glTF assets that were closed`);
	unreachable;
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

function attachGltfSkins(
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
function skinnedMorph(data: GltfData, morph: int32): Result<MorphData, GltfSceneError> {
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

// KHR_materials_unlit: "additional lighting should not be applied", so its node starts as no
// shadow receiver, as three.js's and Godot's importers leave it; setReceiveShadows opts it in.
function unlitMesh(data: GltfData, mesh: int32): boolean {
	const material: int32 = data.meshMaterials[mesh];
	return material != DEFAULT_MATERIAL && data.materials[material].unlit;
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
