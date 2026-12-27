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
import { WGPUFeatureName } from "./constants";
import { stop, stopOnMember } from "./stop";
import { dropAskedPipelines } from "./pipeline";
import { commandsLeft } from "./queue";
import {
	WgLimit,
	wgAdapterIsFallback,
	wgHasFeature,
	wgLimit,
	wgSetup,
	wgShutdown,
} from "./wgpu.h";

@include("webgpu/webgpu.h");
extern const WGPUFeatureName_TimestampQuery: WGPUFeatureName;
extern const WGPUFeatureName_TextureCompressionBC: WGPUFeatureName;
extern const WGPUFeatureName_TextureCompressionETC2: WGPUFeatureName;
extern const WGPUFeatureName_TextureCompressionASTC: WGPUFeatureName;
extern const WGPUFeatureName_Depth32FloatStencil8: WGPUFeatureName;
extern const WGPUFeatureName_DepthClipControl: WGPUFeatureName;
extern const WGPUFeatureName_Float32Filterable: WGPUFeatureName;
extern const WGPUFeatureName_Float32Blendable: WGPUFeatureName;
extern const WGPUFeatureName_RG11B10UfloatRenderable: WGPUFeatureName;
extern const WGPUFeatureName_BGRA8UnormStorage: WGPUFeatureName;
extern const WGPUFeatureName_IndirectFirstInstance: WGPUFeatureName;
extern const WGPUFeatureName_ShaderF16: WGPUFeatureName;
extern const WGPUFeatureName_DualSourceBlending: WGPUFeatureName;

@passC("--use-port=emdawnwebgpu");
@passL("--use-port=emdawnwebgpu");

export const BACKEND = "wgpu";

export function beginUse(): void {}
export function endUse(): void {}

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device === null) {
		stop("requestDevice needs the WGPUDevice the window created");
	}
	if (wgSetup(environment.device) == 0) { stop("the WGPUDevice gave no queue or no limits"); }
	isFallbackAdapter = wgAdapterIsFallback() == 1;
	const sampleCount = cachedCanvas().sampleCount;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("NativeEnvironment.sampleCount", `${sampleCount}`);
	}
	return { id: 1, queue: { id: 1 } };
}

export function formatRenderable(_format: GPUTextureFormat): boolean { return true; }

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

function limitOf(which: WgLimit): int32 { return wgLimit(which) as int32; }

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: limitOf(WgLimit.LIMIT_TEXTURE_DIMENSION_1D),
		maxTextureDimension2D: limitOf(WgLimit.LIMIT_TEXTURE_DIMENSION_2D),
		maxTextureDimension3D: limitOf(WgLimit.LIMIT_TEXTURE_DIMENSION_3D),
		maxTextureArrayLayers: limitOf(WgLimit.LIMIT_TEXTURE_ARRAY_LAYERS),
		maxBindGroups: Math.min(limitOf(WgLimit.LIMIT_BIND_GROUPS), GPU_RESOURCE_GROUP + 1),
		maxSampledTexturesPerShaderStage: Math.min(
			limitOf(WgLimit.LIMIT_SAMPLED_TEXTURES),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxSamplersPerShaderStage: Math.min(
			limitOf(WgLimit.LIMIT_SAMPLERS),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxStorageBuffersPerShaderStage: Math.min(
			limitOf(WgLimit.LIMIT_STORAGE_BUFFERS),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxStorageBuffersInVertexStage: Math.min(
			limitOf(WgLimit.LIMIT_STORAGE_BUFFERS),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxStorageTexturesPerShaderStage: Math.min(
			limitOf(WgLimit.LIMIT_STORAGE_TEXTURES),
			GPU_MAX_BIND_GROUP_ENTRIES,
		),
		maxUniformBuffersPerShaderStage: Math.min(
			limitOf(WgLimit.LIMIT_UNIFORM_BUFFERS),
			GPU_MAX_UNIFORM_BLOCKS,
		),
		maxUniformBufferBindingSize: wgLimit(WgLimit.LIMIT_UNIFORM_BINDING_SIZE),
		maxStorageBufferBindingSize: wgLimit(WgLimit.LIMIT_STORAGE_BINDING_SIZE),
		maxVertexBuffers: Math.min(limitOf(WgLimit.LIMIT_VERTEX_BUFFERS), GPU_MAX_VERTEX_BUFFERS),
		maxVertexAttributes: Math.min(
			limitOf(WgLimit.LIMIT_VERTEX_ATTRIBUTES),
			GPU_MAX_VERTEX_ATTRIBUTES,
		),
		maxColorAttachments: Math.min(
			limitOf(WgLimit.LIMIT_COLOR_ATTACHMENTS),
			GPU_MAX_COLOR_ATTACHMENTS,
		),
		maxComputeWorkgroupSizeX: limitOf(WgLimit.LIMIT_WORKGROUP_SIZE_X),
		maxComputeWorkgroupSizeY: limitOf(WgLimit.LIMIT_WORKGROUP_SIZE_Y),
		maxComputeWorkgroupSizeZ: limitOf(WgLimit.LIMIT_WORKGROUP_SIZE_Z),
		maxComputeInvocationsPerWorkgroup: limitOf(WgLimit.LIMIT_WORKGROUP_INVOCATIONS),
		maxComputeWorkgroupsPerDimension: limitOf(WgLimit.LIMIT_WORKGROUPS_PER_DIMENSION),
		minUniformBufferOffsetAlignment: limitOf(WgLimit.LIMIT_UNIFORM_ALIGNMENT),
		minStorageBufferOffsetAlignment: limitOf(WgLimit.LIMIT_STORAGE_ALIGNMENT),
	};
}

struct FeatureEntry {
	native: WGPUFeatureName;
	name: GPUFeatureName;
}

const FEATURE_TABLE: FeatureEntry[] = [
	{ native: WGPUFeatureName_TimestampQuery, name: "timestamp-query" },
	{ native: WGPUFeatureName_TextureCompressionBC, name: "texture-compression-bc" },
	{ native: WGPUFeatureName_TextureCompressionETC2, name: "texture-compression-etc2" },
	{ native: WGPUFeatureName_TextureCompressionASTC, name: "texture-compression-astc" },
	{ native: WGPUFeatureName_Depth32FloatStencil8, name: "depth32float-stencil8" },
	{ native: WGPUFeatureName_DepthClipControl, name: "depth-clip-control" },
	{ native: WGPUFeatureName_Float32Filterable, name: "float32-filterable" },
	{ native: WGPUFeatureName_Float32Blendable, name: "float32-blendable" },
	{ native: WGPUFeatureName_RG11B10UfloatRenderable, name: "rg11b10ufloat-renderable" },
	{ native: WGPUFeatureName_BGRA8UnormStorage, name: "bgra8unorm-storage" },
	{ native: WGPUFeatureName_IndirectFirstInstance, name: "indirect-first-instance" },
	{ native: WGPUFeatureName_ShaderF16, name: "shader-f16" },
	{ native: WGPUFeatureName_DualSourceBlending, name: "dual-source-blending" },
];

export function features(): GPUSupportedFeatures {
	let bits: uint32 = 0;
	for (const entry of FEATURE_TABLE) {
		if (wgHasFeature(entry.native as int32) != 0) { bits |= featureBit(entry.name); }
	}
	return { bits: bits };
}
