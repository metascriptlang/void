import {
	DEFAULT_ADDRESS_MODE,
	DEFAULT_FILTER,
	GPUSampler,
	GPUSamplerDescriptor,
	labelOf,
	labelText,
	samplerMaxLod,
} from "../types.ms";
import { put, samplerRecords, slotIndex, vacate } from "../pool.ms";
import { clampedAnisotropy } from "../validate.ms";
import { MTLCompareFunction } from "./constants";
import { addressMode, compareFunction, filterMode, mipFilterMode } from "./conv";
import { device } from "./device";
import { stop } from "./stop";
import { MtlSamplerImpl, mtlNewSampler, mtlReleaseSampler } from "./metal.h";

struct SamplerSlot {
	native: Ptr<MtlSamplerImpl>;
}

export let samplers: Vec<SamplerSlot> = [{}];

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	const minFilter = filterMode(descriptor.minFilter ?? DEFAULT_FILTER);
	const magFilter = filterMode(descriptor.magFilter ?? DEFAULT_FILTER);
	const mipFilter = mipFilterMode(descriptor.mipmapFilter ?? DEFAULT_FILTER);
	const maxAnisotropy = clampedAnisotropy(descriptor.maxAnisotropy);
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	const compare = descriptor.compare == null
		? MTLCompareFunction.Never
		: compareFunction(descriptor.compare);
	const native = mtlNewSampler(
		device,
		minFilter as int32,
		magFilter as int32,
		mipFilter as int32,
		addressMode(descriptor.addressModeU ?? DEFAULT_ADDRESS_MODE) as int32,
		addressMode(descriptor.addressModeV ?? DEFAULT_ADDRESS_MODE) as int32,
		addressMode(descriptor.addressModeW ?? DEFAULT_ADDRESS_MODE) as int32,
		descriptor.lodMinClamp,
		maxLod,
		maxAnisotropy,
		compare as int32,
		labelText(descriptor.label),
	);
	if (native == null) {
		stop(`newSamplerStateWithDescriptor failed for ${labelOf(descriptor.label)}`);
	}
	put(samplers, id, { native: native });
}

export function destroySampler(sampler: GPUSampler): void {
	const index = samplerRecords.slotIndex(sampler.id);
	mtlReleaseSampler(samplers[index].native);
	vacate(samplers, sampler.id);
}
