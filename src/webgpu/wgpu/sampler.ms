import {
	DEFAULT_ADDRESS_MODE,
	DEFAULT_FILTER,
	GPUSampler,
	GPUSamplerDescriptor,
	labelOf,
	labelText,
	samplerMaxLod,
} from "../types.ms";
import { clampedAnisotropy } from "../validate.ms";
import { put, samplerRecords, slotIndex, vacate } from "../pool.ms";
import { addressMode, compareFunction, filterMode, mipmapFilterMode } from "./conv";
import { stop } from "./stop";
import { WgSamplerImpl, wgCreateSampler, wgReleaseSampler } from "./wgpu.h";

export const NO_SAMPLER = null as unknown as Ptr<WgSamplerImpl>;

struct SamplerSlot {
	native: Ptr<WgSamplerImpl>;
}

export let samplers: Vec<SamplerSlot> = [{}];

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	const magFilter = filterMode(descriptor.magFilter ?? DEFAULT_FILTER);
	const minFilter = filterMode(descriptor.minFilter ?? DEFAULT_FILTER);
	const mipmapFilter = mipmapFilterMode(descriptor.mipmapFilter ?? DEFAULT_FILTER);
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	const compare = descriptor.compare;
	const native = wgCreateSampler(
		addressMode(descriptor.addressModeU ?? DEFAULT_ADDRESS_MODE) as int32,
		addressMode(descriptor.addressModeV ?? DEFAULT_ADDRESS_MODE) as int32,
		addressMode(descriptor.addressModeW ?? DEFAULT_ADDRESS_MODE) as int32,
		magFilter as int32,
		minFilter as int32,
		mipmapFilter as int32,
		descriptor.lodMinClamp,
		maxLod,
		compare == null ? 0 : compareFunction(compare) as int32,
		clampedAnisotropy(descriptor.maxAnisotropy),
		labelText(descriptor.label),
	);
	if (native == null) { stop(`wgpuDeviceCreateSampler failed for ${labelOf(descriptor.label)}`); }
	put(samplers, id, { native: native });
}

export function destroySampler(sampler: GPUSampler): void {
	const index = samplerRecords.slotIndex(sampler.id);
	wgReleaseSampler(samplers[index].native);
	vacate(samplers, sampler.id);
}
