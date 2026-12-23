import { vulkanViewCreate, vulkanViewDestroy } from "../vulkan.h";
import { ASPECT_DEPTH, ASPECT_STENCIL, LAYOUT_SHADER_READ_ONLY, viewType } from "../conv";
import { ResourceError, checked } from "../status";
import { GPUTextureViewDescriptor } from "../../types.ms";
import { ViewRecord, put, textureRecords, vacate, viewRecords } from "../../pool.ms";
import { retire } from "./retire";
import { NO_ALLOCATION, RetiredKind, TextureNative, ViewNative, VulkanResources } from "./state";

export function createNativeView(
	texture: TextureNative,
	dimension: string,
	baseMip: int32,
	mipCount: int32,
	baseLayer: int32,
	layerCount: int32,
): Result<ViewNative, ResourceError> {
	let native: uint64 = 0;
	try checked(vulkanViewCreate(
		texture.native,
		viewType(dimension),
		texture.info.native,
		texture.info.aspect,
		baseMip as uint32,
		mipCount as uint32,
		baseLayer as uint32,
		layerCount as uint32,
		native,
	));
	let binding = native;
	if (texture.info.aspect == (ASPECT_DEPTH | ASPECT_STENCIL) && texture.rest.layout == LAYOUT_SHADER_READ_ONLY) {
		const depthOnly = checked(vulkanViewCreate(
			texture.native,
			viewType(dimension),
			texture.info.native,
			ASPECT_DEPTH,
			baseMip as uint32,
			mipCount as uint32,
			baseLayer as uint32,
			layerCount as uint32,
			binding,
		));
		if (!depthOnly.ok) {
			vulkanViewDestroy(native);
			return Result.err(depthOnly.error);
		}
	}
	return Result.ok({ native: native, binding: binding });
}

export function createView(ref r: VulkanResources, view: ViewRecord, descriptor: GPUTextureViewDescriptor): Result<void, ResourceError> {
	const texture = r.textures[textureRecords.slotIndex(view.texture)];
	const native = try createNativeView(texture, view.dimension, view.baseMip, view.mipCount, view.baseLayer, view.layerCount);
	put(r.views, view.id, native);
	return Result.ok(null);
}

export function destroyView(ref r: VulkanResources, id: uint32): void {
	const index = viewRecords.slotIndex(id);
	retire(r, RetiredKind.View, r.views[index].native, NO_ALLOCATION);
	if (r.views[index].binding != r.views[index].native) {
		retire(r, RetiredKind.View, r.views[index].binding, NO_ALLOCATION);
	}
	vacate(r.views, id);
}
