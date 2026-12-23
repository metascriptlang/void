import { dx12SamplerCreate } from "../d3d12.h";
import { NativeError, checked, stop } from "../frame.ms";
import {
	GPUSamplerDescriptor,
	addressModeNative,
	compareNative,
	linearFilter,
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
const COMPARISON_NEVER: int32 = 1;
const ADDRESS_WRAP: int32 = 1;
const ADDRESS_MIRROR: int32 = 2;
const ADDRESS_CLAMP: int32 = 3;
const ADDRESS_MODES: int32[] = [ADDRESS_CLAMP, ADDRESS_WRAP, ADDRESS_MIRROR];
const COMPARE_FUNCTIONS: int32[] = [1, 2, 3, 4, 5, 6, 7, 8];

export function samplerKeyOf(descriptor: GPUSamplerDescriptor): SamplerKey {
	const magLinear = linearFilter(descriptor.magFilter ?? "", "GPUSamplerDescriptor.magFilter", "d3d12");
	const minLinear = linearFilter(descriptor.minFilter ?? "", "GPUSamplerDescriptor.minFilter", "d3d12");
	const mipLinear = linearFilter(descriptor.mipmapFilter ?? "", "GPUSamplerDescriptor.mipmapFilter", "d3d12");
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
		addressU: addressModeNative(ADDRESS_MODES, descriptor.addressModeU ?? "", "GPUSamplerDescriptor.addressModeU", "d3d12"),
		addressV: addressModeNative(ADDRESS_MODES, descriptor.addressModeV ?? "", "GPUSamplerDescriptor.addressModeV", "d3d12"),
		addressW: addressModeNative(ADDRESS_MODES, descriptor.addressModeW ?? "", "GPUSamplerDescriptor.addressModeW", "d3d12"),
		maxAnisotropy: maxAnisotropy,
		compare: compare == null ? COMPARISON_NEVER : compareNative(COMPARE_FUNCTIONS, compare, "GPUSamplerDescriptor.compare", "d3d12"),
		minLod: descriptor.lodMinClamp,
		maxLod: samplerMaxLod(descriptor.lodMaxClamp),
	};
}

function sameSampler(a: SamplerKey, b: SamplerKey): boolean {
	return a.filter == b.filter && a.addressU == b.addressU && a.addressV == b.addressV && a.addressW == b.addressW
		&& a.maxAnisotropy == b.maxAnisotropy && a.compare == b.compare && a.minLod == b.minLod && a.maxLod == b.maxLod;
}

function samplerIndex(ref d: Descriptors, key: SamplerKey): Result<int32, NativeError> {
	for (let i: int32 = 0; i < d.samplerKeys.length; i++) {
		if (sameSampler(d.samplerKeys[i], key)) { return Result.ok(i); }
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
		handleAt(d.samplers, index),
	));
	d.samplerKeys.push(key);
	return Result.ok(index);
}

export function createSampler(ref d: Descriptors, id: uint32, descriptor: GPUSamplerDescriptor): Result<void, NativeError> {
	const index = try samplerIndex(d, samplerKeyOf(descriptor));
	put(d.samplerNatives, id, index);
	return Result.ok(null);
}

export function destroySampler(ref d: Descriptors, id: uint32): void {
	vacate(d.samplerNatives, id);
}
