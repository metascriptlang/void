import { vulkanViewCreate, vulkanViewDestroy } from "../vulkan.h";
import { ASPECT_DEPTH, ASPECT_STENCIL, LAYOUT_SHADER_READ_ONLY } from "../constants";
import { viewType } from "../conv";
import { ResourceError, checked } from "../status";
import { GPUTextureViewDescriptor } from "../../types.ms";
import { ViewRecord, put, textureRecords, vacate, viewRecords } from "../../pool.ms";
import { retire } from "./retire";
import { NO_ALLOCATION, RetiredKind, TextureNative, ViewNative, VulkanResources } from "./state";

function newView(
	texture: TextureNative,
	aspect: uint32,
	view: ViewRecord,
): Result<uint64, ResourceError> {
	let native: uint64 = 0;
	try checked(vulkanViewCreate(
		texture.native,
		viewType(view.dimension),
		texture.info.native,
		aspect,
		view.baseMip as uint32,
		view.mipCount as uint32,
		view.baseLayer as uint32,
		view.layerCount as uint32,
		native,
	));
	return Result.ok(native);
}

export function createNativeView(
	texture: TextureNative,
	view: ViewRecord,
): Result<ViewNative, ResourceError> {
	const native = try newView(texture, texture.info.aspect, view);
	const bothAspects = texture.info.aspect == (ASPECT_DEPTH | ASPECT_STENCIL);
	if (!bothAspects || texture.rest.layout != LAYOUT_SHADER_READ_ONLY) {
		return Result.ok({ native: native, binding: native });
	}
	const depthOnly = newView(texture, ASPECT_DEPTH, view);
	if (!depthOnly.ok) {
		vulkanViewDestroy(native);
		return Result.err(depthOnly.error);
	}
	return Result.ok({ native: native, binding: depthOnly.value });
}

export function createView(
	ref r: VulkanResources,
	view: ViewRecord,
	descriptor: GPUTextureViewDescriptor,
): Result<void, ResourceError> {
	const texture = r.textures[textureRecords.slotIndex(view.texture)];
	put(r.views, view.id, try createNativeView(texture, view));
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
