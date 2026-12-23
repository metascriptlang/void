import { TextureId } from "../texture";
import { isCurrent, liveCount } from "../slots";
import { DrawContext } from "./context";

// A mesh or a material of a DrawContext, named as M6 names a node (slots.ms). It names nothing
// once its last holder has released it.
export struct MeshId {
	store: int32;
	index: int32;
	generation: int32;
}

export struct MaterialId {
	store: int32;
	index: int32;
	generation: int32;
}

export const NO_MESH: MeshId = { store: 0, index: -1, generation: 0 };
export const NO_MATERIAL: MaterialId = { store: 0, index: -1, generation: 0 };

export enum HandleError {
	StaleMesh,
	StaleMaterial,
	OnlyPinned,
	NotPinned,
	StaleTexture,
	ForeignMesh,
	ForeignMaterial,
	ForeignTexture,
}

export function issuedMesh(this context: DrawContext, id: MeshId): boolean {
	return id.store == context.serial;
}

export function issuedMaterial(this context: DrawContext, id: MaterialId): boolean {
	return id.store == context.serial;
}

export function issuedTexture(this context: DrawContext, id: TextureId): boolean {
	return id.store == context.serial;
}

export function hasMesh(this context: DrawContext, id: MeshId): boolean {
	if (context.closed || !context.issuedMesh(id)) { return false; }
	return context.meshSlots.isCurrent(id.index, id.generation);
}

export function hasMaterial(this context: DrawContext, id: MaterialId): boolean {
	if (context.closed || !context.issuedMaterial(id)) { return false; }
	return context.materialSlots.isCurrent(id.index, id.generation);
}

export function meshRefusal(this context: DrawContext, id: MeshId): HandleError {
	return context.issuedMesh(id) ? HandleError.StaleMesh : HandleError.ForeignMesh;
}

export function materialRefusal(this context: DrawContext, id: MaterialId): HandleError {
	return context.issuedMaterial(id) ? HandleError.StaleMaterial : HandleError.ForeignMaterial;
}

export function textureRefusal(this context: DrawContext, id: TextureId): HandleError {
	return context.issuedTexture(id) ? HandleError.StaleTexture : HandleError.ForeignTexture;
}

export function liveMeshes(this context: DrawContext): int32 {
	return context.meshSlots.liveCount();
}

export function liveMaterials(this context: DrawContext): int32 {
	return context.materialSlots.liveCount();
}

export function hasTexture(this context: DrawContext, id: TextureId): boolean {
	if (context.closed || !context.issuedTexture(id)) { return false; }
	return context.textureSlots.isCurrent(id.index, id.generation);
}

export function liveTextures(this context: DrawContext): int32 {
	return context.textureSlots.liveCount();
}
