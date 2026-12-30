import {
	GPUAdapterInfo,
	GPUSupportedFeatures,
	GPUTextureFormat,
} from "../types.ms";
import { isDepthFormat } from "../types/formats.ms";
import { BACKEND } from "../dummy/stop";
import { isClearable } from "./texture";

export { BACKEND } from "../dummy/stop";
export { beginUse, endUse, limits, setup, shutdown } from "../dummy/adapter";

export function adapterInfo(): GPUAdapterInfo {
	return { backend: BACKEND, originTopLeft: true, device: "", isFallbackAdapter: true };
}

export function features(): GPUSupportedFeatures { return { bits: 0 }; }

export function formatRenderable(format: GPUTextureFormat): boolean {
	return isDepthFormat(format) || isClearable(format);
}
