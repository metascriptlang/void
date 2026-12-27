import { vulkanSamplerCreate } from "../vulkan.h";
import { addressMode, compareOp, filter } from "../conv";
import { ResourceError, checked } from "../status";
import {
	DEFAULT_ADDRESS_MODE,
	DEFAULT_FILTER,
	GPUSamplerDescriptor,
	samplerMaxLod,
} from "../../types.ms";
import { clampedAnisotropy } from "../../validate.ms";
import { put, slotOf, vacate } from "../../pool.ms";
import { retire } from "./retire";
import { NO_ALLOCATION, RetiredKind, VulkanResources } from "./state";

export function createSampler(
	ref r: VulkanResources,
	id: uint32,
	descriptor: GPUSamplerDescriptor,
): Result<void, ResourceError> {
	let native: uint64 = 0;
	try checked(vulkanSamplerCreate(
		filter(descriptor.magFilter ?? DEFAULT_FILTER),
		filter(descriptor.minFilter ?? DEFAULT_FILTER),
		filter(descriptor.mipmapFilter ?? DEFAULT_FILTER),
		addressMode(descriptor.addressModeU ?? DEFAULT_ADDRESS_MODE),
		addressMode(descriptor.addressModeV ?? DEFAULT_ADDRESS_MODE),
		addressMode(descriptor.addressModeW ?? DEFAULT_ADDRESS_MODE),
		descriptor.lodMinClamp,
		samplerMaxLod(descriptor.lodMaxClamp),
		descriptor.compare == null ? -1 : compareOp(descriptor.compare),
		clampedAnisotropy(descriptor.maxAnisotropy) as uint32,
		native,
	));
	put(r.samplers, id, native);
	return Result.ok(null);
}

export function destroySampler(ref r: VulkanResources, id: uint32): void {
	retire(r, RetiredKind.Sampler, r.samplers[slotOf(id)], NO_ALLOCATION);
	vacate(r.samplers, id);
}
