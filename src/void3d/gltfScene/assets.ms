import { PassState, passState } from "../../gpu/door";
import {
	DrawContext,
	MeshId,
	MaterialId,
	HandleError,
	releaseMaterial,
	releaseMesh,
	releaseTexture,
	releaseUniforms,
} from "../draw";
import { UniformBlock } from "../material";
import { TextureId } from "../texture";
import { GltfMeshBinding } from "./bindings";

// The block a GltfPhysical is drawn from, `material` its place in the document's.
export struct GltfPhysicalBlock {
	material: int32;
	flags: float32;
	block: UniformBlock;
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

export function isClosed(this assets: GltfAssets): boolean {
	return assets.closed;
}

export function releaseHolds(assets: GltfAssets): Result<void, HandleError> {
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

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on glTF assets that were closed`);
	unreachable;
}
