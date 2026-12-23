import { GPUSampler, GPUSamplerDescriptor, linearFilter } from "../types.ms";
import { addressMode, compareFunction } from "./conv";

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	const minLinear = linearFilter(descriptor.minFilter ?? "", "GPUSamplerDescriptor.minFilter", "dummy");
	const magLinear = linearFilter(descriptor.magFilter ?? "", "GPUSamplerDescriptor.magFilter", "dummy");
	const mipLinear = linearFilter(descriptor.mipmapFilter ?? "", "GPUSamplerDescriptor.mipmapFilter", "dummy");
	addressMode(descriptor.addressModeU ?? "", "GPUSamplerDescriptor.addressModeU");
	addressMode(descriptor.addressModeV ?? "", "GPUSamplerDescriptor.addressModeV");
	addressMode(descriptor.addressModeW ?? "", "GPUSamplerDescriptor.addressModeW");
	if (descriptor.compare != null) { compareFunction(descriptor.compare, "GPUSamplerDescriptor.compare"); }
}

export function destroySampler(sampler: GPUSampler): void {}
