import { GPU_MAX_ANISOTROPY } from "../types/constants.ms";
import { GPUSamplerDescriptor } from "../types/descriptors.ms";
import { refuse, stop } from "../types/stop.ms";

@noinline export function checkedSamplerAnisotropy(maxAnisotropy: int32, allLinear: boolean): void {
	if (maxAnisotropy > 1 && !allLinear) {
		stop(
			"GPUSamplerDescriptor.maxAnisotropy above 1 needs linear magFilter, minFilter and " +
				"mipmapFilter",
		);
	}
}

// A lodMaxClamp of 0 means WebGPU's default of 32.
export function samplerMaxLod(lodMaxClamp: float32): float32 {
	return lodMaxClamp == 0 ? 32.0 : lodMaxClamp;
}

@noinline export function checkedSamplerLod(lodMinClamp: float32, lodMaxClamp: float32): float32 {
	const maxLod = samplerMaxLod(lodMaxClamp);
	if (maxLod < lodMinClamp) {
		stop(`GPUSamplerDescriptor.lodMaxClamp ${maxLod} is below lodMinClamp ${lodMinClamp}`);
	}
	return maxLod;
}

export function samplerRefusal(descriptor: GPUSamplerDescriptor): string {
	const mag: string = descriptor.magFilter ?? "";
	const min: string = descriptor.minFilter ?? "";
	const mip: string = descriptor.mipmapFilter ?? "";
	if (descriptor.maxAnisotropy < 0) {
		return `GPUSamplerDescriptor.maxAnisotropy ${descriptor.maxAnisotropy} is below 1`;
	}
	if (descriptor.maxAnisotropy > 1 && (mag != "linear" || min != "linear" || mip != "linear")) {
		return "GPUSamplerDescriptor.maxAnisotropy above 1 needs linear magFilter, minFilter " +
			"and mipmapFilter";
	}
	if (descriptor.lodMinClamp < 0) {
		return `GPUSamplerDescriptor.lodMinClamp ${descriptor.lodMinClamp} is negative`;
	}
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	if (maxLod < descriptor.lodMinClamp) {
		return `GPUSamplerDescriptor.lodMaxClamp ${maxLod} is below lodMinClamp ` +
			`${descriptor.lodMinClamp}`;
	}
	return "";
}

// WebGPU createSampler: the used maxAnisotropy is clamped to what the platform supports.
export function clampedAnisotropy(maxAnisotropy: int32): int32 {
	return maxAnisotropy == 0 ? 1 : Math.min(maxAnisotropy, GPU_MAX_ANISOTROPY);
}

export function checkedSampler(descriptor: GPUSamplerDescriptor): void {
	refuse(samplerRefusal(descriptor));
}
