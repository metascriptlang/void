import { GltfData, GltfMaterial, DEFAULT_MATERIAL, NO_TEXTURE_INDEX } from "../gltf";
import { MAP_ROLES, NO_MAP, PHYSICAL_MAPS } from "../gltfPhysical";
import type { GltfPhysical } from "../gltfPhysical";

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
	for (const map of physical.maps) {
		if (map.texture < 0 || map.texture >= textureCount) { return false; }
	}
	for (const at of physical.roles) {
		if (at < NO_MAP || at >= physical.maps.length) { return false; }
	}
	return true;
}

function hasTextureOrNone(texture: int32, textureCount: int32): boolean {
	return texture >= NO_TEXTURE_INDEX && texture < textureCount;
}

export function isConsistent(data: GltfData): boolean {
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
