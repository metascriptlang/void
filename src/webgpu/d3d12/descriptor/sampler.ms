import { dx12SamplerCreate } from "../d3d12.h";
import { COMPARISON_NEVER, compareFunction } from "../conv.ms";
import { NativeError, checked, stop } from "../frame.ms";
import {
	DEFAULT_ADDRESS_MODE,
	GPUAddressMode,
	GPUSamplerDescriptor,
	samplerMaxLod,
} from "../../types.ms";
import { clampedAnisotropy } from "../../validate.ms";
import { put, vacate } from "../../pool.ms";
import { grownCopy, handleAt } from "./heap.ms";
import { Descriptors, SamplerKey } from "./state.ms";

const MAX_SAMPLER_COUNT: int32 = 2048;
const FILTER_MIP_LINEAR: int32 = 0x01;
const FILTER_MAG_LINEAR: int32 = 0x04;
const FILTER_MIN_LINEAR: int32 = 0x10;
const FILTER_COMPARISON: int32 = 0x80;
const FILTER_ANISOTROPIC: int32 = 0x55;
const ADDRESS_WRAP: int32 = 1;
const ADDRESS_MIRROR: int32 = 2;
const ADDRESS_CLAMP: int32 = 3;

function addressMode(mode: GPUAddressMode): int32 {
	return match (mode) {
		"clamp-to-edge" => ADDRESS_CLAMP,
		"repeat" => ADDRESS_WRAP,
		"mirror-repeat" => ADDRESS_MIRROR,
	};
}

export function samplerKeyOf(descriptor: GPUSamplerDescriptor): SamplerKey {
	const magLinear = descriptor.magFilter == "linear";
	const minLinear = descriptor.minFilter == "linear";
	const mipLinear = descriptor.mipmapFilter == "linear";
	const compare = descriptor.compare;
	const maxAnisotropy = clampedAnisotropy(descriptor.maxAnisotropy);
	let filter: int32 = 0;
	if (maxAnisotropy > 1) {
		filter = FILTER_ANISOTROPIC;
	} else {
		if (mipLinear) { filter |= FILTER_MIP_LINEAR; }
		if (magLinear) { filter |= FILTER_MAG_LINEAR; }
		if (minLinear) { filter |= FILTER_MIN_LINEAR; }
	}
	if (compare != null) { filter |= FILTER_COMPARISON; }
	return {
		filter: filter,
		addressU: addressMode(descriptor.addressModeU ?? DEFAULT_ADDRESS_MODE),
		addressV: addressMode(descriptor.addressModeV ?? DEFAULT_ADDRESS_MODE),
		addressW: addressMode(descriptor.addressModeW ?? DEFAULT_ADDRESS_MODE),
		maxAnisotropy: maxAnisotropy,
		compare: compare == null
			? COMPARISON_NEVER
			: compareFunction(compare),
		minLod: descriptor.lodMinClamp,
		maxLod: samplerMaxLod(descriptor.lodMaxClamp),
	};
}

function samplerIndex(ref d: Descriptors, key: SamplerKey): Result<int32, NativeError> {
	for (let i: int32 = 0; i < d.samplerKeys.length; i++) {
		if (d.samplerKeys[i] == key) { return Result.ok(i); }
	}
	const index = d.samplerKeys.length as int32;
	if (index == MAX_SAMPLER_COUNT) { stop(`more than ${MAX_SAMPLER_COUNT} distinct samplers`); }
	if (index == d.samplers.capacity) { d.samplers = try grownCopy(d.device, d.samplers, index); }
	try checked(dx12SamplerCreate(
		d.device,
		key.filter,
		key.addressU,
		key.addressV,
		key.addressW,
		key.maxAnisotropy as uint32,
		key.compare,
		key.minLod as float64,
		key.maxLod as float64,
		d.samplers.handleAt(index),
	));
	d.samplerKeys.push(key);
	return Result.ok(index);
}

export function createSampler(
	ref d: Descriptors,
	id: uint32,
	descriptor: GPUSamplerDescriptor,
): Result<void, NativeError> {
	const index = try samplerIndex(d, samplerKeyOf(descriptor));
	put(d.samplerNatives, id, index);
	return Result.ok(null);
}

export function destroySampler(ref d: Descriptors, id: uint32): void {
	vacate(d.samplerNatives, id);
}
