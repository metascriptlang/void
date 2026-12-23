import { vec3, Vec3, Quat, Mat4, identityQuat } from "../../math/math3d";
import { GltfLevels } from "../gltfLevels";
import { GltfLight } from "../gltfLight";
import { GltfPhysical, GltfTextureTransform } from "../gltfPhysical";
import { GltfPointerTrack } from "../gltfPointer";
import { ImageEntry } from "../../assets/imageLoad";
import { GltfPoseTrack, GltfWeightTrack } from "../gltfCurve";
import { MorphData } from "../morphGeometry";
import { SkinInfluences } from "../skinInfluences";
import { SkinPartition } from "../skinPartition";
import { TextureData } from "../texture";
import { MeshData } from "../meshData";

export const NO_MESH: int32 = -1;
export const DEFAULT_MATERIAL: int32 = -1;
export const NO_TEXTURE_INDEX: int32 = -1;

export struct GltfTransform {
	position: Vec3;
	rotation: Quat;
	scale: Vec3;
}

// A primitive as KHR_materials_variants' `variant` shows it: `mesh` in place of its node's own, a
// mesh of its own because a material decides how its vertices are laid out.
export struct GltfVariantMesh {
	variant: string;
	mesh: int32;
}

export struct GltfNode {
	name: string;
	// KHR_node_visibility: it starts invisible, and all under it.
	hidden: boolean;
	light: GltfLight | null;
	variants: Vec<GltfVariantMesh>;
	mesh: int32;
	skin: int32 | null;
	skinMeshes: Vec<int32>;
	morph: int32 | null;
	weights: Vec<float32>;
	local: GltfTransform;
	children: Vec<int32>;
	// How many of its first children draw its own mesh, one per primitive; 0 when `mesh` does.
	primitives: int32;
	// The lower levels of detail stand among the children, for the graph to be one tree.
	levels: GltfLevels | null;
}

// glTF 2.0 §3.9.4 alphaMode; the decoder stays free of the renderer, gltfScene.ms maps it.
export enum GltfAlphaMode {
	Opaque,
	Mask,
	Blend,
}

export const GLTF_DEFAULT_CUTOFF: float32 = 0.5;

// pbrMetallicRoughness' factors, each in 0..1 and the glTF default 1 when the file names none;
// roughness is above 0, the endpoint the BRDF has no response for (material.ms pbrBlock).
export struct GltfPbr {
	metallic: float32;
	roughness: float32;
}

export const GLTF_DEFAULT_PBR: GltfPbr = { metallic: 1.0, roughness: 1.0 };

export struct GltfPbrMaps {
	metalRough: int32;
	occlusion: int32;
	occlusionStrength: float32;
	occlusionUvB: boolean;
}

// The base colour factor is already in the vertex colours of every mesh that names this
// material: a glTF primitive has one material, and the lit block carries no colour.
// `alphaKill` is `alphaCutoff` under MASK, 0 otherwise. `emissiveTexture` names a texture exactly
// when the material emits (a non-zero `emissive` and `emissiveStrength`); one with no emissive
// map of its own names the loader's 1x1 white texture, as M37's emissive key requires a map. The
// same white stands in for a base colour texture when an emitting or normal-mapped material has
// none, so `texture` is a texture whenever either role is. A material's textures share one filter
// and wrap, because the renderer reads its emissive and normal maps with the base texture's
// sampler (draw.ms textureFits); a white is made with the sampler its material's textures use.
// `emissive` is glTF's linear `emissiveFactor`; `emissiveStrength` is
// KHR_materials_emissive_strength's, default 1.
export struct GltfMaterial {
	name: string;
	texture: int32;
	doubleSided: boolean;
	alphaMode: GltfAlphaMode;
	alphaKill: float32;
	emissiveTexture: int32;
	emissive: Vec3;
	emissiveStrength: float32;
	normalTexture: int32;
	uvTransform: GltfTextureTransform;
	pbr: GltfPbr | null;
	pbrMaps: GltfPbrMaps | null;
	unlit: boolean;
	// What a stock key cannot draw, read under the Physical import: the scene draws the material
	// from it alone, and the texture and pbr fields above name nothing.
	physical: GltfPhysical | null;
	// A POINTS or LINES primitive's: unlit, one pixel wide, coloured by its vertices.
	lines: boolean;
	// The extensions the file names here and the material is not drawn with.
	undrawn: Vec<string>;
}

export struct GltfAnimation {
	name: string;
	tracks: Vec<GltfPoseTrack>;
	weightTracks: Vec<GltfWeightTrack>;
	// KHR_animation_pointer's, which gltfPointerPose.ms plays.
	pointerTracks: Vec<GltfPointerTrack>;
	// The pointers it names and is played without.
	leftOut: Vec<string>;
}

export struct GltfMorph {
	meshIndex: int32;
	firstPrimitive: int32;
	targetCount: int32;
	data: Readonly<MorphData>;
	meshWeights: Vec<float32>;
}

export struct GltfSkin {
	joints: Vec<int32>;
	inverseBindMatrices: Mat4[];
	skeleton: int32 | null;
}

export struct GltfSkinMesh {
	vertexSources: Vec<int32>;
	mesh: MeshData;
	influences: SkinInfluences;
	partition: SkinPartition;
}

export struct GltfData {
	skins: Vec<GltfSkin>;
	skinMeshes: Vec<GltfSkinMesh | null>;
	morphs: Vec<GltfMorph>;
	meshes: Vec<MeshData>;
	meshMaterials: Vec<int32>;
	materials: Vec<GltfMaterial>;
	textures: Vec<TextureData>;
	// The entry holding texture i's image when the decode left it to its caller (GltfImages); its
	// TextureData then has the sampling and no pixels. Shorter than `textures`, or null, past the
	// last texture the document itself names. Whoever opened the entries keeps them held.
	textureImages: Vec<ImageEntry | null> | null;
	nodes: Vec<GltfNode>;
	sceneRoots: Vec<int32>;
	animations: Vec<GltfAnimation>;
}

// The index of a mesh added with what is known of it in the lists beside `meshes`.
export function addMesh(
	ref data: GltfData, sink mesh: MeshData, material: int32, skin: GltfSkinMesh | null = null,
): int32 {
	const index: int32 = data.meshes.length as int32;
	data.meshes.push(mesh);
	data.skinMeshes.push(skin);
	data.meshMaterials.push(material);
	return index;
}

export function identityTransform(): GltfTransform {
	return { position: vec3(0.0, 0.0, 0.0), rotation: identityQuat(), scale: vec3(1.0, 1.0, 1.0) };
}
