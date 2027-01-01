import {
	GPUAdapterInfo,
	GPUSupportedFeatures,
	GPUTextureFormat,
	featureBit,
} from "../types.ms";
import { isDepthFormat } from "../types/formats.ms";
import { BACKEND } from "../dummy/stop";
import { isDrawable } from "./format";

export { BACKEND } from "../dummy/stop";
export { beginUse, endUse, limits, setup, shutdown } from "../dummy/adapter";

export function adapterInfo(): GPUAdapterInfo {
	return { backend: BACKEND, originTopLeft: true, device: "", isFallbackAdapter: true };
}

export function features(): GPUSupportedFeatures {
	const bits = featureBit("float32-filterable") | featureBit("float32-blendable")
		| featureBit("rg11b10ufloat-renderable") | featureBit("depth-clip-control");
	return { bits };
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	return isDepthFormat(format) || isDrawable(format);
}
