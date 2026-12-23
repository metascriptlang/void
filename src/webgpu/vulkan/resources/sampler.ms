import { vulkanSamplerCreate } from "../vulkan.h";
import { addressMode, compareOp, filter } from "../conv";
import { ResourceError, checked } from "../status";
import { GPUSamplerDescriptor, samplerMaxLod } from "../../types.ms";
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
		filter(descriptor.magFilter ?? "", "GPUSamplerDescriptor.magFilter"),
		filter(descriptor.minFilter ?? "", "GPUSamplerDescriptor.minFilter"),
		filter(descriptor.mipmapFilter ?? "", "GPUSamplerDescriptor.mipmapFilter"),
		addressMode(descriptor.addressModeU ?? "", "GPUSamplerDescriptor.addressModeU"),
		addressMode(descriptor.addressModeV ?? "", "GPUSamplerDescriptor.addressModeV"),
		addressMode(descriptor.addressModeW ?? "", "GPUSamplerDescriptor.addressModeW"),
		descriptor.lodMinClamp,
		samplerMaxLod(descriptor.lodMaxClamp),
		compareOp(descriptor.compare, "GPUSamplerDescriptor.compare"),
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
