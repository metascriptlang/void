import {
	GPUCanvasConfiguration,
	GPUSupportedFeatures,
	GPUSupportedLimits,
} from "../types/deviceInfo.ms";
import { isDepthFormat } from "../types/formats.ms";
import { GPUTextureFormat } from "../types/names.ms";
import { refuse } from "../types/stop.ms";

let deviceLimits: GPUSupportedLimits = { maxBindGroups: 0 };
let deviceFeatures: GPUSupportedFeatures = { bits: 0 };
let canvas: GPUCanvasConfiguration = {
	format: "rgba8unorm",
	depthFormat: "depth32float",
	sampleCount: 1,
};

@inline export function cachedLimits(): GPUSupportedLimits { return deviceLimits; }
@inline export function cachedFeatures(): GPUSupportedFeatures { return deviceFeatures; }
@inline export function cachedCanvas(): GPUCanvasConfiguration { return canvas; }

export function cacheLimits(limits: GPUSupportedLimits): void { deviceLimits = limits; }
export function cacheFeatures(features: GPUSupportedFeatures): void { deviceFeatures = features; }

export function canvasRefusal(color: string, depth: string | null, sampleCount: int32): string {
	if (color == "") { return "NativeEnvironment.colorFormat is required"; }
	if (isDepthFormat(color)) {
		return `NativeEnvironment.colorFormat '${color}' is not supported`;
	}
	if (depth != null && !isDepthFormat(depth)) {
		return `NativeEnvironment.depthFormat '${depth}' is not supported`;
	}
	if (sampleCount < 0) { return `NativeEnvironment.sampleCount ${sampleCount} is negative`; }
	return "";
}

export function cacheCanvas(
	colorFormat: GPUTextureFormat,
	depthFormat: GPUTextureFormat | null,
	sampleCount: int32,
): void {
	refuse(canvasRefusal(colorFormat, depthFormat, sampleCount));
	canvas = {
		format: colorFormat,
		depthFormat: depthFormat,
		sampleCount: sampleCount == 0 ? 1 : sampleCount,
	};
}
