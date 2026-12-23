import { stop } from "./stop";
import { GPUDevice, GPUSupportedFeatures, GPUSupportedLimits } from "../webgpu/types.ms";
import "../webgpu/device.ms";

// h3d.impl.Driver.Feature, with the members a reader here asks about. Heaps compiles compute out
// of its GL driver, so the device's own limits answer Compute and StorageBuffers. StorageBuffers
// means some stage reads one (GL counts the compute stage); a vertex stage reading one also needs
// VertexStorage, which GLES 3.1 may lack while it has StorageBuffers. Float32Filterable is
// WebGPU's float32-filterable: without it a filtering sampler cannot read R32f, Rg32f or Rgba32f.
// DepthClipControl is depth-clip-control: without it no pipeline takes RenderState.depthClamp.
// PolygonModeLine is polygon-mode-line, native only: without it no pipeline takes RenderState.wireframe.
// An asset ships one file for BC and one for ETC2 with ASTC (Godot resource_importer_texture.cpp:959-992),
// so the second feature needs both.
export enum Feature {
	Compute,
	StorageBuffers,
	TimestampQuery,
	VertexStorage,
	Float32Filterable,
	DepthClipControl,
	PolygonModeLine,
	TextureCompressionBc,
	TextureCompressionEtc2Astc,
}

let current: GPUDevice = { id: 0, queue: { id: 0 } };

// Called with the device each doorSetup makes, so an answer is the current device's and never
// the one a context loss took away; doorShutdown hands it the cleared device.
export function featureSetup(device: GPUDevice): void {
	current = device;
}

// Whether a device is set up to answer hasFeature.
export function hasDevice(): boolean { return current.id != 0; }

export function featureName(feature: Feature): string {
	return match (feature) {
		Feature.Compute => "Compute",
		Feature.StorageBuffers => "StorageBuffers",
		Feature.TimestampQuery => "TimestampQuery",
		Feature.VertexStorage => "VertexStorage",
		Feature.Float32Filterable => "Float32Filterable",
		Feature.DepthClipControl => "DepthClipControl",
		Feature.PolygonModeLine => "PolygonModeLine",
		Feature.TextureCompressionBc => "TextureCompressionBc",
		Feature.TextureCompressionEtc2Astc => "TextureCompressionEtc2Astc",
	};
}

export function featureOn(
	feature: Feature, limits: GPUSupportedLimits, features: GPUSupportedFeatures,
): boolean {
	return match (feature) {
		Feature.Compute => limits.maxComputeInvocationsPerWorkgroup > 0,
		Feature.StorageBuffers => limits.maxStorageBuffersPerShaderStage > 0,
		Feature.TimestampQuery => features.has("timestamp-query"),
		Feature.VertexStorage => limits.maxStorageBuffersInVertexStage > 0,
		Feature.Float32Filterable => features.has("float32-filterable"),
		Feature.DepthClipControl => features.has("depth-clip-control"),
		Feature.PolygonModeLine => features.has("polygon-mode-line"),
		Feature.TextureCompressionBc => features.has("texture-compression-bc"),
		Feature.TextureCompressionEtc2Astc => features.has("texture-compression-etc2") &&
			features.has("texture-compression-astc"),
	};
}

export function hasFeature(feature: Feature): boolean {
	if (current.id == 0) { stop("hasFeature " + featureName(feature) + " with no device set up"); }
	return featureOn(feature, current.limits(), current.features());
}

// Whether the device set up now is a CPU implementation (GPUAdapterInfo.isFallbackAdapter), whose
// compute costs the frame more than the same work on the CPU.
export function onFallbackAdapter(): boolean {
	if (current.id == 0) { stop("onFallbackAdapter with no device set up"); }
	return current.getAdapterInfo().isFallbackAdapter;
}

// The longest side a 2D texture can have on the device set up now.
export function longestTextureSide(): int32 {
	if (current.id == 0) { stop("longestTextureSide with no device set up"); }
	return current.limits().maxTextureDimension2D;
}

// The most bytes of a buffer a shader can bind as storage on the device set up now.
export function largestStorageBinding(): int64 {
	if (current.id == 0) { stop("largestStorageBinding with no device set up"); }
	return current.limits().maxStorageBufferBindingSize;
}

export function featureRefusal(feature: Feature, call: string): string {
	return call + " needs the " + featureName(feature) +
		" feature, which this device does not have";
}

export function requireFeature(feature: Feature, call: string): void {
	if (!hasFeature(feature)) { stop(featureRefusal(feature, call)); }
}
