import {
	vulkanDeviceFeatures,
	vulkanFormatOptimalFeatures,
	vulkanTimestampValidBits,
} from "../vulkan.h";
import {
	FORMAT_FEATURE_COLOR_ATTACHMENT,
	FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND,
	FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT,
	FORMAT_FEATURE_FILTER_LINEAR,
} from "../constants";
import { formatInfo } from "../conv";
import { AdapterLimit, adapterLimit } from "../limits";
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

const INT32_LIMIT: int64 = 2147483647;

function capped(limit: AdapterLimit, ceiling: int64): int32 {
	return Math.min(adapterLimit(limit), ceiling) as int32;
}

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: capped(AdapterLimit.TextureDimension1D, INT32_LIMIT),
		maxTextureDimension2D: capped(AdapterLimit.TextureDimension2D, INT32_LIMIT),
		maxTextureDimension3D: capped(AdapterLimit.TextureDimension3D, INT32_LIMIT),
		maxTextureArrayLayers: capped(AdapterLimit.TextureArrayLayers, INT32_LIMIT),
		maxBindGroups: capped(AdapterLimit.BindGroups, GPU_RESOURCE_GROUP + 1),
		maxSampledTexturesPerShaderStage: capped(
			AdapterLimit.SampledTexturesPerStage,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxSamplersPerShaderStage: capped(AdapterLimit.SamplersPerStage, GPU_MAX_STAGE_BINDINGS),
		maxStorageBuffersPerShaderStage: capped(
			AdapterLimit.StorageBuffersPerStage,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxStorageBuffersInVertexStage: capped(
			AdapterLimit.StorageBuffersPerStage,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxStorageTexturesPerShaderStage: capped(
			AdapterLimit.StorageTexturesPerStage,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxUniformBuffersPerShaderStage: capped(
			AdapterLimit.UniformBuffersPerStage,
			GPU_MAX_UNIFORM_BLOCKS,
		),
		maxUniformBufferBindingSize: adapterLimit(AdapterLimit.UniformBufferBindingSize),
		maxStorageBufferBindingSize: adapterLimit(AdapterLimit.StorageBufferBindingSize),
		maxVertexBuffers: capped(AdapterLimit.VertexBuffers, GPU_MAX_VERTEX_BUFFERS),
		maxVertexAttributes: capped(AdapterLimit.VertexAttributes, GPU_MAX_VERTEX_ATTRIBUTES),
		maxColorAttachments: capped(AdapterLimit.ColorAttachments, GPU_MAX_COLOR_ATTACHMENTS),
		maxComputeWorkgroupSizeX: capped(AdapterLimit.WorkgroupSizeX, INT32_LIMIT),
		maxComputeWorkgroupSizeY: capped(AdapterLimit.WorkgroupSizeY, INT32_LIMIT),
		maxComputeWorkgroupSizeZ: capped(AdapterLimit.WorkgroupSizeZ, INT32_LIMIT),
		maxComputeInvocationsPerWorkgroup: capped(AdapterLimit.WorkgroupInvocations, INT32_LIMIT),
		maxComputeWorkgroupsPerDimension: capped(AdapterLimit.WorkgroupsPerDimension, INT32_LIMIT),
		minUniformBufferOffsetAlignment: capped(AdapterLimit.UniformOffsetAlignment, INT32_LIMIT),
		minStorageBufferOffsetAlignment: capped(AdapterLimit.StorageOffsetAlignment, INT32_LIMIT),
	};
}

function formatFeatures(format: GPUTextureFormat): uint32 {
	const native = formatInfo(format, natives.depthStencil, "features format").native;
	return vulkanFormatOptimalFeatures(native);
}

export function features(): GPUSupportedFeatures {
	let bits: uint32 = 0;
	const float32 = formatFeatures("r32float") &
		formatFeatures("rg32float") &
		formatFeatures("rgba32float");
	if ((float32 & FORMAT_FEATURE_FILTER_LINEAR) != 0) { bits |= featureBit("float32-filterable"); }
	if ((float32 & FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND) != 0) {
		bits |= featureBit("float32-blendable");
	}
	const renderable = FORMAT_FEATURE_COLOR_ATTACHMENT | FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND;
	if ((formatFeatures("rg11b10ufloat") & renderable) == renderable) {
		bits |= featureBit("rg11b10ufloat-renderable");
	}
	if (vulkanTimestampValidBits() != 0) { bits |= featureBit("timestamp-query"); }
	const ofDevice = featureBit("indirect-first-instance") |
		featureBit("depth-clip-control") |
		featureBit("polygon-mode-line") |
		featureBit("texture-compression-bc") |
		featureBit("texture-compression-etc2") |
		featureBit("texture-compression-astc");
	bits |= vulkanDeviceFeatures() & ofDevice;
	return { bits: bits };
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	const info = formatInfo(format, natives.depthStencil, "formatRenderable format");
	const wanted = info.depth
		? FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT
		: FORMAT_FEATURE_COLOR_ATTACHMENT;
	return (vulkanFormatOptimalFeatures(info.native) & wanted) != 0;
}
