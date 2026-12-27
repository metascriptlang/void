import "./lost";
import {
	GPUAdapterInfo,
	GPUDevice,
	GPUFeatureName,
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUTextureFormat,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	featureBit,
} from "../types.ms";
import { NativeEnvironment } from "../types/nativeHandles.ms";
import { cachedCanvas } from "../validate.ms";
import { Limit, WGPUFeatureName, checkMirroredConstants } from "./constants";
import { formatInfo } from "./conv";
import { stop, stopOnMember } from "./stop";
import { dropAskedPipelines } from "./pipeline";
import { commandsLeft } from "./queue";
import { wgAdapterIsFallback, wgHasFeature, wgLimit, wgSetup, wgShutdown } from "./wgpu.h";

@passC("--use-port=emdawnwebgpu");
@passL("--use-port=emdawnwebgpu");

export const BACKEND = "wgpu";

export function beginUse(): void {}
export function endUse(): void {}

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device === null) {
		stop("requestDevice needs the WGPUDevice the window created");
	}
	checkMirroredConstants();
	if (wgSetup(environment.device) == 0) { stop("the WGPUDevice gave no queue or no limits"); }
	isFallbackAdapter = wgAdapterIsFallback() == 1;
	const sampleCount = cachedCanvas().sampleCount;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("NativeEnvironment.sampleCount", `${sampleCount}`);
	}
	return { id: 1, queue: { id: 1 } };
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	formatInfo(format, "formatRenderable format");
	return true;
}

export function shutdown(): void {
	dropAskedPipelines();
	wgShutdown();
	commandsLeft();
}

let isFallbackAdapter = false;

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "webgpu",
		originTopLeft: true,
		device: "",
		isFallbackAdapter,
	};
}

function limitOf(which: Limit): int32 { return wgLimit(which as int32) as int32; }

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: limitOf(Limit.TextureDimension1D),
		maxTextureDimension2D: limitOf(Limit.TextureDimension2D),
		maxTextureDimension3D: limitOf(Limit.TextureDimension3D),
		maxTextureArrayLayers: limitOf(Limit.TextureArrayLayers),
		maxBindGroups: Math.min(limitOf(Limit.BindGroups), GPU_RESOURCE_GROUP + 1),
		maxSampledTexturesPerShaderStage: Math.min(
			limitOf(Limit.SampledTextures),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxSamplersPerShaderStage: Math.min(limitOf(Limit.Samplers), GPU_MAX_BIND_GROUP_ENTRIES),
		maxStorageBuffersPerShaderStage: Math.min(
			limitOf(Limit.StorageBuffers),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxStorageBuffersInVertexStage: Math.min(
			limitOf(Limit.StorageBuffers),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxStorageTexturesPerShaderStage: Math.min(
			limitOf(Limit.StorageTextures),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxUniformBuffersPerShaderStage: Math.min(
			limitOf(Limit.UniformBuffers),
			GPU_MAX_UNIFORM_BLOCKS,
		),
		maxUniformBufferBindingSize: wgLimit(Limit.UniformBindingSize as int32),
		maxStorageBufferBindingSize: wgLimit(Limit.StorageBindingSize as int32),
		maxVertexBuffers: Math.min(limitOf(Limit.VertexBuffers), GPU_MAX_VERTEX_BUFFERS),
		maxVertexAttributes: Math.min(limitOf(Limit.VertexAttributes), GPU_MAX_VERTEX_ATTRIBUTES),
		maxColorAttachments: Math.min(limitOf(Limit.ColorAttachments), GPU_MAX_COLOR_ATTACHMENTS),
		maxComputeWorkgroupSizeX: limitOf(Limit.WorkgroupSizeX),
		maxComputeWorkgroupSizeY: limitOf(Limit.WorkgroupSizeY),
		maxComputeWorkgroupSizeZ: limitOf(Limit.WorkgroupSizeZ),
		maxComputeInvocationsPerWorkgroup: limitOf(Limit.WorkgroupInvocations),
		maxComputeWorkgroupsPerDimension: limitOf(Limit.WorkgroupsPerDimension),
		minUniformBufferOffsetAlignment: limitOf(Limit.UniformAlignment),
		minStorageBufferOffsetAlignment: limitOf(Limit.StorageAlignment),
	};
}

struct FeatureEntry {
	native: WGPUFeatureName;
	name: GPUFeatureName;
}

const FEATURE_TABLE: FeatureEntry[] = [
	{ native: WGPUFeatureName.TimestampQuery, name: "timestamp-query" },
	{ native: WGPUFeatureName.TextureCompressionBC, name: "texture-compression-bc" },
	{ native: WGPUFeatureName.TextureCompressionETC2, name: "texture-compression-etc2" },
	{ native: WGPUFeatureName.TextureCompressionASTC, name: "texture-compression-astc" },
	{ native: WGPUFeatureName.Depth32FloatStencil8, name: "depth32float-stencil8" },
	{ native: WGPUFeatureName.DepthClipControl, name: "depth-clip-control" },
	{ native: WGPUFeatureName.Float32Filterable, name: "float32-filterable" },
	{ native: WGPUFeatureName.Float32Blendable, name: "float32-blendable" },
	{ native: WGPUFeatureName.RG11B10UfloatRenderable, name: "rg11b10ufloat-renderable" },
	{ native: WGPUFeatureName.BGRA8UnormStorage, name: "bgra8unorm-storage" },
	{ native: WGPUFeatureName.IndirectFirstInstance, name: "indirect-first-instance" },
	{ native: WGPUFeatureName.ShaderF16, name: "shader-f16" },
	{ native: WGPUFeatureName.DualSourceBlending, name: "dual-source-blending" },
];

export function features(): GPUSupportedFeatures {
	let bits: uint32 = 0;
	for (const entry of FEATURE_TABLE) {
		if (wgHasFeature(entry.native as int32) != 0) { bits |= featureBit(entry.name); }
	}
	return { bits: bits };
}
