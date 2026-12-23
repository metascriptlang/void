import { IDENTITY_TEXTURE_TRANSFORM, readsUvSet } from "../gltfPhysical";
import { Rgba } from "../meshData";
import { NO_TEXTURE_INDEX, GltfAlphaMode, GltfMaterial } from "./data";
import { GltfMaterialImport } from "./inputs";

// `realUvs`: some role names an image, so its primitives need their TEXCOORD_0; a material that
// only emits through the white texture reads no UV.
export struct MaterialRead {
	material: GltfMaterial;
	factor: Rgba;
	realUvs: boolean;
	// The TEXCOORD the mesh's first uv set is read from: an unlit material has one image, at any
	// set.
	uvSet: int32;
	emits: boolean;
	transformRead: boolean;
	// KHR_texture_transform is optional here and its maps differ, so none of them moves its UVs.
	stillUvs: boolean;
}

// What the meshes are drawn with: the document's `named` materials, then those made for its
// primitives, each once: `unnamed` for one that names none, and by material the one of `lines`.
export struct MaterialReads {
	reads: Vec<MaterialRead>;
	model: GltfMaterialImport;
	named: int32;
	unnamed: int32;
	lines: Map<int32, int32>;
}

export function defaultRead(): MaterialRead {
	return {
		material: {
			texture: NO_TEXTURE_INDEX, doubleSided: false,
			alphaMode: GltfAlphaMode.Opaque, alphaKill: 0.0,
			emissiveTexture: NO_TEXTURE_INDEX, emissive: { x: 0.0, y: 0.0, z: 0.0 },
			emissiveStrength: 1.0, normalTexture: NO_TEXTURE_INDEX,
			uvTransform: IDENTITY_TEXTURE_TRANSFORM, pbr: null, pbrMaps: null, unlit: false,
		},
		factor: { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 },
		realUvs: false,
		uvSet: 0,
		emits: false,
		transformRead: false,
		stillUvs: false,
	};
}

// Which streams the vertices of its meshes hold, and which of them it reads from a file: a material
// drawn by its physical program holds them all.
export function takesUvs(this read: Readonly<MaterialRead>): boolean {
	return read.material.physical !== null || read.material.texture != NO_TEXTURE_INDEX;
}

export function takesSecondUvs(this read: Readonly<MaterialRead>): boolean {
	const maps = read.material.pbrMaps;
	return read.material.physical !== null || (maps !== null && maps.occlusionUvB);
}

export function readsSecondUvs(this read: Readonly<MaterialRead>): boolean {
	const physical = read.material.physical;
	return physical === null ? read.takesSecondUvs() : physical.readsUvSet(1);
}

export function takesTangents(this read: Readonly<MaterialRead>): boolean {
	return read.material.physical !== null || read.material.normalTexture != NO_TEXTURE_INDEX;
}
