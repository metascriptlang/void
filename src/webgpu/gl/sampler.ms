import { GPUSampler, GPUSamplerDescriptor, linearFilter, samplerMaxLod } from "../types.ms";
import { put, samplerRecords, slotIndex, vacate } from "../pool.ms";
import { clampedAnisotropy } from "../validate.ms";
import { cacheInvalidateTextureSampler } from "./cache";
import { extensionOn } from "./calls";
import {
	GL_CLAMP_TO_EDGE,
	GL_COMPARE_REF_TO_TEXTURE,
	GL_LINEAR,
	GL_LINEAR_MIPMAP_LINEAR,
	GL_LINEAR_MIPMAP_NEAREST,
	GL_MAX_TEXTURE_MAX_ANISOTROPY,
	GL_NEAREST,
	GL_NEAREST_MIPMAP_LINEAR,
	GL_NEAREST_MIPMAP_NEAREST,
	GL_SAMPLER,
	GL_TEXTURE_COMPARE_FUNC,
	GL_TEXTURE_COMPARE_MODE,
	GL_TEXTURE_MAG_FILTER,
	GL_TEXTURE_MAX_ANISOTROPY,
	GL_TEXTURE_MAX_LOD,
	GL_TEXTURE_MIN_FILTER,
	GL_TEXTURE_MIN_LOD,
	GL_TEXTURE_WRAP_R,
	GL_TEXTURE_WRAP_S,
	GL_TEXTURE_WRAP_T,
} from "./constants";
import { addressMode, compareFunction } from "./conv";
import { nameObject } from "./debugGroup";
import { deferGlErrorCheck } from "./errors";
import { setSamplerBorderColor } from "./profile";
import {
	oglCreateSampler,
	oglDeleteSampler,
	oglGetInteger,
	oglSamplerParameterf,
	oglSamplerParameteri,
} from "./glCalls";

struct SamplerSlot {
	native: uint32;
}

let samplers: Vec<SamplerSlot> = [{}];

@inline export function samplerNameOf(id: uint32): uint32 {
	return samplers[samplerRecords.slotIndex(id)].native;
}

export let dummySampler: uint32 = 0;

export function openDummySampler(): void {
	dummySampler = oglCreateSampler();
	oglSamplerParameteri(dummySampler, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
	oglSamplerParameteri(dummySampler, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
	oglSamplerParameteri(dummySampler, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
	oglSamplerParameteri(dummySampler, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
	oglSamplerParameteri(dummySampler, GL_TEXTURE_WRAP_R, GL_CLAMP_TO_EDGE);
}

export function closeDummySampler(): void {
	cacheInvalidateTextureSampler(0, dummySampler);
	oglDeleteSampler(dummySampler);
	dummySampler = 0;
}

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	const minLinear = linearFilter(
		descriptor.minFilter ?? "",
		"GPUSamplerDescriptor.minFilter",
		"gl",
	);
	const magLinear = linearFilter(
		descriptor.magFilter ?? "",
		"GPUSamplerDescriptor.magFilter",
		"gl",
	);
	const mipLinear = linearFilter(
		descriptor.mipmapFilter ?? "",
		"GPUSamplerDescriptor.mipmapFilter",
		"gl",
	);
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	const native = oglCreateSampler();
	let minFilter = minLinear ? GL_LINEAR_MIPMAP_NEAREST : GL_NEAREST_MIPMAP_NEAREST;
	if (mipLinear) { minFilter = minLinear ? GL_LINEAR_MIPMAP_LINEAR : GL_NEAREST_MIPMAP_LINEAR; }
	oglSamplerParameteri(native, GL_TEXTURE_MIN_FILTER, minFilter);
	oglSamplerParameteri(native, GL_TEXTURE_MAG_FILTER, magLinear ? GL_LINEAR : GL_NEAREST);
	oglSamplerParameterf(native, GL_TEXTURE_MIN_LOD, descriptor.lodMinClamp);
	oglSamplerParameterf(native, GL_TEXTURE_MAX_LOD, maxLod);
	oglSamplerParameteri(
		native,
		GL_TEXTURE_WRAP_S,
		addressMode(descriptor.addressModeU ?? "", "GPUSamplerDescriptor.addressModeU"),
	);
	oglSamplerParameteri(
		native,
		GL_TEXTURE_WRAP_T,
		addressMode(descriptor.addressModeV ?? "", "GPUSamplerDescriptor.addressModeV"),
	);
	oglSamplerParameteri(
		native,
		GL_TEXTURE_WRAP_R,
		addressMode(descriptor.addressModeW ?? "", "GPUSamplerDescriptor.addressModeW"),
	);
	setSamplerBorderColor(native);
	const compare = descriptor.compare;
	if (compare == null) {
		oglSamplerParameteri(native, GL_TEXTURE_COMPARE_MODE, 0);
	} else {
		oglSamplerParameteri(native, GL_TEXTURE_COMPARE_MODE, GL_COMPARE_REF_TO_TEXTURE);
		oglSamplerParameteri(
			native,
			GL_TEXTURE_COMPARE_FUNC,
			compareFunction(compare, "GPUSamplerDescriptor.compare"),
		);
	}
	setSamplerAnisotropy(native, clampedAnisotropy(descriptor.maxAnisotropy));
	nameObject(GL_SAMPLER, native, descriptor.label);
	deferGlErrorCheck("createSampler", descriptor.label);
	const slot: SamplerSlot = { native: native };
	put(samplers, id, slot);
}

// A driver without the extension draws as if the author had asked for 1.
function setSamplerAnisotropy(native: uint32, maxAnisotropy: int32): void {
	if (
		maxAnisotropy > 1 &&
		(extensionOn("EXT_texture_filter_anisotropic") ||
			extensionOn("ARB_texture_filter_anisotropic"))
	) {
		oglSamplerParameteri(
			native,
			GL_TEXTURE_MAX_ANISOTROPY,
			Math.min(maxAnisotropy, oglGetInteger(GL_MAX_TEXTURE_MAX_ANISOTROPY)),
		);
	}
}

export function destroySampler(sampler: GPUSampler): void {
	const index = samplerRecords.slotIndex(sampler.id);
	cacheInvalidateTextureSampler(0, samplers[index].native);
	oglDeleteSampler(samplers[index].native);
	vacate(samplers, sampler.id);
}
