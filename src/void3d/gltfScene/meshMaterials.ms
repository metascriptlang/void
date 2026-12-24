import {
	GltfData,
	GltfMaterial,
	GltfAlphaMode,
	DEFAULT_MATERIAL,
	NO_TEXTURE_INDEX,
	IDENTITY_TEXTURE_TRANSFORM,
} from "../gltf";
import { vec3 } from "../../math/math3d";

export const DEFAULT_SOURCE: GltfMaterial = {
	texture: NO_TEXTURE_INDEX, doubleSided: false, alphaMode: GltfAlphaMode.Opaque, alphaKill: 0.0,
	emissiveTexture: NO_TEXTURE_INDEX, emissive: vec3(0.0, 0.0, 0.0), emissiveStrength: 1.0,
	normalTexture: NO_TEXTURE_INDEX, uvTransform: IDENTITY_TEXTURE_TRANSFORM, unlit: false,
};

export function usesDefaultMaterial(data: GltfData): boolean {
	for (const material of data.meshMaterials) {
		if (material == DEFAULT_MATERIAL) { return true; }
	}
	return false;
}

// KHR_materials_unlit: "additional lighting should not be applied", so its node starts as no
// shadow receiver, as three.js's and Godot's importers leave it; setReceiveShadows opts it in.
export function unlitMesh(data: GltfData, mesh: int32): boolean {
	const material: int32 = data.meshMaterials[mesh];
	return material != DEFAULT_MATERIAL && data.materials[material].unlit;
}
