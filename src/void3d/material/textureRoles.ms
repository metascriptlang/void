import {
	BACK_VIEW_SLOT,
	DISSOLVE_VIEW_SLOT,
	DISSOLVE_SAMPLER_SLOT,
	EMISSIVE_VIEW_SLOT,
	NORMAL_VIEW_SLOT,
	METAL_ROUGH_VIEW_SLOT,
	OCCLUSION_VIEW_SLOT,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
} from "../gpu3d";
import { TextureId } from "../texture";
import { Material } from "../material";
import { ImageViewId, NO_SAMPLER, NO_VIEW, SamplerId } from "../../gpu/handles";

export function namesTexture(this material: Material): boolean {
	return material.texture.isTexture();
}

// A material's context textures by role: 0 `texture`, 1 `backTexture`, 2 `dissolveTexture`,
// 3 `emissiveTexture`, 4 `normalTexture`, 5 `metalRoughTexture`, 6 `occlusionTexture`.
export const MATERIAL_TEXTURE_ROLES: int32 = 7;
export const NORMAL_TEXTURE_ROLE: int32 = 4;

export function textureOf(this material: Material, role: int32): TextureId {
	if (role == 0) { return material.texture; }
	if (role == 1) { return material.backTexture; }
	if (role == 2) { return material.dissolveTexture; }
	if (role == 3) { return material.emissiveTexture; }
	if (role == NORMAL_TEXTURE_ROLE) { return material.normalTexture; }
	return role == 5 ? material.metalRoughTexture : material.occlusionTexture;
}

export function viewSlotOf(role: int32): int32 {
	if (role == 0) { return 0; }
	if (role == 1) { return BACK_VIEW_SLOT; }
	if (role == 2) { return DISSOLVE_VIEW_SLOT; }
	if (role == 3) { return EMISSIVE_VIEW_SLOT; }
	if (role == NORMAL_TEXTURE_ROLE) { return NORMAL_VIEW_SLOT; }
	return role == 5 ? METAL_ROUGH_VIEW_SLOT : OCCLUSION_VIEW_SLOT;
}

// The sampler slot a role binds its texture's sampler at; -1 for a role that reads with the base
// texture's.
export function samplerSlotOf(role: int32): int32 {
	if (role == 0) { return 0; }
	return role == 2 ? DISSOLVE_SAMPLER_SLOT : -1;
}

// Whether `role` names no texture and no raw handle at its slots, so a program that reads it takes
// the context's stand-in (draw.ms standInViewOf).
export function leavesUnset(this material: Material, role: int32): boolean {
	const sampler: int32 = samplerSlotOf(role);
	return !material.textureOf(role).isTexture() && material.rawView(viewSlotOf(role)) == NO_VIEW &&
		(sampler < 0 || material.rawSampler(sampler) == NO_SAMPLER);
}

// The roles whose texels are colour, so their alpha must match the program's (M27); the noise,
// the normal map and the pbr maps are data.
export function colorRole(role: int32): boolean {
	return role != 2 && role < 4;
}

export function rawView(this material: Material, slot: int32): ImageViewId {
	if (slot == REFLECTION_VIEW_SLOT) { return material.texture15; }
	if (slot == 5) { return material.texture5; }
	if (slot > 3) { return NO_VIEW; }
	if (slot == 0) { return material.texture0; }
	if (slot == 1) { return material.texture1; }
	return slot == 2 ? material.texture2 : material.texture3;
}

export function rawSampler(this material: Material, slot: int32): SamplerId {
	if (slot == REFLECTION_SAMPLER_SLOT) { return material.sampler8; }
	return slot == 0 ? material.sampler0 : material.sampler1;
}
