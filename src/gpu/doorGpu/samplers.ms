import { createSampler, destroy, isAlive } from "../../webgpu/device.ms";
import {
	GPUAddressMode,
	GPUFilterMode,
	GPUMipmapFilterMode,
	GPUSampler,
} from "../../webgpu/types.ms";
import { FilterMode, Wrap } from "../state";
import { device } from "./device";
import { forgetApplied } from "./openPass";
import { NO_SAMPLER, SamplerId } from "../handles";

const FILTERS: GPUFilterMode[2] = ["nearest", "linear"];
// TextureMipFilter None, Nearest, Linear: None is a nearest mip filter whose lod range the caller
// ends at level 0, as on sokol.
const MIP_FILTERS: GPUMipmapFilterMode[3] = ["nearest", "nearest", "linear"];
const WRAPS: GPUAddressMode[3] = ["clamp-to-edge", "repeat", "mirror-repeat"];

export function doorMakeSampler(filter: int32, wrap: int32): SamplerId {
	const f = FILTERS[filter as FilterMode as int32];
	const w = WRAPS[wrap as Wrap as int32];
	return device.createSampler({
		label: "makeSampler",
		addressModeU: w,
		addressModeV: w,
		magFilter: f,
		minFilter: f,
	}).id as SamplerId;
}

export function doorMakeComparisonSampler(filter: int32, wrap: int32): SamplerId {
	const f = FILTERS[filter as FilterMode as int32];
	const w = WRAPS[wrap as Wrap as int32];
	return device.createSampler({
		label: "makeComparisonSampler",
		addressModeU: w,
		addressModeV: w,
		magFilter: f,
		minFilter: f,
		compare: "less-equal",
	}).id as SamplerId;
}

// Ordinals of FilterMode, TextureMipFilter and Wrap (void3d/textureMip.ms `doorCall`).
export function doorMakeSamplerEx(
	minFilter: int32, magFilter: int32, mipFilter: int32, wrapU: int32, wrapV: int32,
	minLod: float32, maxLod: float32, maxAnisotropy: int32,
): SamplerId {
	if (minFilter < 0 || minFilter >= 2 || magFilter < 0 || magFilter >= 2 || mipFilter < 0 ||
		mipFilter >= 3 || wrapU < 0 || wrapU >= 3 || wrapV < 0 || wrapV >= 3) { return NO_SAMPLER; }
	if (!(minLod >= 0.0) || !(maxLod > 0.0) || maxLod < minLod) { return NO_SAMPLER; }
	if (maxAnisotropy < 1 || maxAnisotropy > 16) { return NO_SAMPLER; }
	if (maxAnisotropy > 1 && (minFilter != 1 || magFilter != 1 || mipFilter != 2)) {
		return NO_SAMPLER;
	}
	return device.createSampler({
		label: "makeSamplerEx",
		addressModeU: WRAPS[wrapU],
		addressModeV: WRAPS[wrapV],
		magFilter: FILTERS[magFilter],
		minFilter: FILTERS[minFilter],
		mipmapFilter: MIP_FILTERS[mipFilter],
		lodMinClamp: minLod,
		lodMaxClamp: maxLod,
		maxAnisotropy,
	}).id as SamplerId;
}

export function doorSamplerAlive(sampler: SamplerId): boolean {
	const handle: GPUSampler = { id: sampler };
	return handle.isAlive();
}

export function doorDestroySampler(sampler: SamplerId): void {
	if (sampler == NO_SAMPLER) { return; }
	const handle: GPUSampler = { id: sampler };
	forgetApplied();
	handle.destroy();
}

test "the sampler tables hold one entry per member of the enum that indexes them" {
	assert FILTERS.length as int32 == (FilterMode.Linear as int32) + 1;
	assert WRAPS.length as int32 == (Wrap.Mirror as int32) + 1;
}
