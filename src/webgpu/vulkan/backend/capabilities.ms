import {
	vulkanAdapterLimit,
	vulkanDeviceFeatures,
	vulkanFormatOptimalFeatures,
	vulkanTimestampValidBits,
} from "../vulkan.h";
import { formatInfo } from "../conv";
import {
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUTextureFormat,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_STAGE_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	featureBit,
} from "../../types.ms";
import { natives } from "./device";

const LIMIT_TEXTURE_DIMENSION_1D: int32 = 0;
const LIMIT_TEXTURE_DIMENSION_2D: int32 = 1;
const LIMIT_TEXTURE_DIMENSION_3D: int32 = 2;
const LIMIT_TEXTURE_ARRAY_LAYERS: int32 = 3;
const LIMIT_BIND_GROUPS: int32 = 4;
const LIMIT_SAMPLED_TEXTURES_PER_STAGE: int32 = 5;
const LIMIT_SAMPLERS_PER_STAGE: int32 = 6;
const LIMIT_STORAGE_BUFFERS_PER_STAGE: int32 = 7;
const LIMIT_STORAGE_TEXTURES_PER_STAGE: int32 = 8;
const LIMIT_UNIFORM_BUFFERS_PER_STAGE: int32 = 9;
const LIMIT_UNIFORM_BUFFER_BINDING_SIZE: int32 = 10;
const LIMIT_STORAGE_BUFFER_BINDING_SIZE: int32 = 11;
const LIMIT_VERTEX_BUFFERS: int32 = 12;
const LIMIT_VERTEX_ATTRIBUTES: int32 = 13;
const LIMIT_COLOR_ATTACHMENTS: int32 = 14;
const LIMIT_WORKGROUP_SIZE_X: int32 = 15;
const LIMIT_WORKGROUP_SIZE_Y: int32 = 16;
const LIMIT_WORKGROUP_SIZE_Z: int32 = 17;
const LIMIT_WORKGROUP_INVOCATIONS: int32 = 18;
const LIMIT_WORKGROUPS_PER_DIMENSION: int32 = 19;
const LIMIT_UNIFORM_OFFSET_ALIGNMENT: int32 = 20;
const LIMIT_STORAGE_OFFSET_ALIGNMENT: int32 = 21;
const INT32_LIMIT: int64 = 2147483647;
const FORMAT_FEATURE_COLOR_ATTACHMENT: uint32 = 0x80;
const FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND: uint32 = 0x100;
const FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT: uint32 = 0x200;
const FORMAT_FEATURE_FILTER_LINEAR: uint32 = 0x1000;

function capped(limit: int32, ceiling: int64): int32 {
	return Math.min(vulkanAdapterLimit(limit), ceiling) as int32;
}

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: capped(LIMIT_TEXTURE_DIMENSION_1D, INT32_LIMIT),
		maxTextureDimension2D: capped(LIMIT_TEXTURE_DIMENSION_2D, INT32_LIMIT),
		maxTextureDimension3D: capped(LIMIT_TEXTURE_DIMENSION_3D, INT32_LIMIT),
		maxTextureArrayLayers: capped(LIMIT_TEXTURE_ARRAY_LAYERS, INT32_LIMIT),
		maxBindGroups: capped(LIMIT_BIND_GROUPS, (GPU_RESOURCE_GROUP + 1) as int64),
		maxSampledTexturesPerShaderStage: capped(LIMIT_SAMPLED_TEXTURES_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxSamplersPerShaderStage: capped(LIMIT_SAMPLERS_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxStorageBuffersPerShaderStage: capped(LIMIT_STORAGE_BUFFERS_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxStorageBuffersInVertexStage: capped(LIMIT_STORAGE_BUFFERS_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxStorageTexturesPerShaderStage: capped(LIMIT_STORAGE_TEXTURES_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxUniformBuffersPerShaderStage: capped(LIMIT_UNIFORM_BUFFERS_PER_STAGE, GPU_MAX_UNIFORM_BLOCKS as int64),
		maxUniformBufferBindingSize: vulkanAdapterLimit(LIMIT_UNIFORM_BUFFER_BINDING_SIZE),
		maxStorageBufferBindingSize: vulkanAdapterLimit(LIMIT_STORAGE_BUFFER_BINDING_SIZE),
		maxVertexBuffers: capped(LIMIT_VERTEX_BUFFERS, GPU_MAX_VERTEX_BUFFERS as int64),
		maxVertexAttributes: capped(LIMIT_VERTEX_ATTRIBUTES, GPU_MAX_VERTEX_ATTRIBUTES as int64),
		maxColorAttachments: capped(LIMIT_COLOR_ATTACHMENTS, GPU_MAX_COLOR_ATTACHMENTS as int64),
		maxComputeWorkgroupSizeX: capped(LIMIT_WORKGROUP_SIZE_X, INT32_LIMIT),
		maxComputeWorkgroupSizeY: capped(LIMIT_WORKGROUP_SIZE_Y, INT32_LIMIT),
		maxComputeWorkgroupSizeZ: capped(LIMIT_WORKGROUP_SIZE_Z, INT32_LIMIT),
		maxComputeInvocationsPerWorkgroup: capped(LIMIT_WORKGROUP_INVOCATIONS, INT32_LIMIT),
		maxComputeWorkgroupsPerDimension: capped(LIMIT_WORKGROUPS_PER_DIMENSION, INT32_LIMIT),
		minUniformBufferOffsetAlignment: capped(LIMIT_UNIFORM_OFFSET_ALIGNMENT, INT32_LIMIT),
		minStorageBufferOffsetAlignment: capped(LIMIT_STORAGE_OFFSET_ALIGNMENT, INT32_LIMIT),
	};
}

function formatFeatures(format: GPUTextureFormat): uint32 {
	return vulkanFormatOptimalFeatures(formatInfo(format, natives.depthStencil, "features format").native);
}

export function features(): GPUSupportedFeatures {
	let bits: uint32 = 0;
	const float32 = formatFeatures("r32float") & formatFeatures("rg32float") & formatFeatures("rgba32float");
	if ((float32 & FORMAT_FEATURE_FILTER_LINEAR) != 0) { bits |= featureBit("float32-filterable"); }
	if ((float32 & FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND) != 0) { bits |= featureBit("float32-blendable"); }
	const renderable = FORMAT_FEATURE_COLOR_ATTACHMENT | FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND;
	if ((formatFeatures("rg11b10ufloat") & renderable) == renderable) { bits |= featureBit("rg11b10ufloat-renderable"); }
	if (vulkanTimestampValidBits() != 0) { bits |= featureBit("timestamp-query"); }
	bits |= vulkanDeviceFeatures() & (featureBit("indirect-first-instance") | featureBit("depth-clip-control") | featureBit("polygon-mode-line")
		| featureBit("texture-compression-bc") | featureBit("texture-compression-etc2") | featureBit("texture-compression-astc"));
	return { bits: bits };
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	const info = formatInfo(format, natives.depthStencil, "formatRenderable format");
	const features = vulkanFormatOptimalFeatures(info.native);
	return (features & (info.depth ? FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT : FORMAT_FEATURE_COLOR_ATTACHMENT)) != 0;
}
