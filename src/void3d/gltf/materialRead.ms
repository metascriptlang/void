import { IDENTITY_TEXTURE_TRANSFORM } from "../gltfPhysical";
import { Rgba } from "../meshData";
import { NO_TEXTURE_INDEX, GltfAlphaMode, GltfMaterial } from "./data";

// `realUvs`: some role names an image, so its primitives need their TEXCOORD_0; a material that
// only emits through the white texture reads no UV.
export struct MaterialRead {
	material: GltfMaterial;
	factor: Rgba;
	realUvs: boolean;
	// The TEXCOORD the mesh's first uv set is read from: an unlit material has one image, at any set.
	uvSet: int32;
	emits: boolean;
	transformRead: boolean;
	// KHR_texture_transform is optional here and its maps differ, so none of them moves its UVs.
	stillUvs: boolean;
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
