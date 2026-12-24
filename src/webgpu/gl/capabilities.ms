import {
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUTextureFormat,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_STAGE_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	featureBit,
} from "../types.ms";
import {
	GL_MAX_3D_TEXTURE_SIZE,
	GL_MAX_ARRAY_TEXTURE_LAYERS,
	GL_MAX_COLOR_ATTACHMENTS,
	GL_MAX_COMPUTE_IMAGE_UNIFORMS,
	GL_MAX_COMPUTE_SHADER_STORAGE_BLOCKS,
	GL_MAX_COMPUTE_WORK_GROUP_COUNT,
	GL_MAX_COMPUTE_WORK_GROUP_INVOCATIONS,
	GL_MAX_COMPUTE_WORK_GROUP_SIZE,
	GL_MAX_FRAGMENT_UNIFORM_COMPONENTS,
	GL_MAX_SHADER_STORAGE_BLOCK_SIZE,
	GL_MAX_TEXTURE_IMAGE_UNITS,
	GL_MAX_TEXTURE_SIZE,
	GL_MAX_VERTEX_UNIFORM_COMPONENTS,
} from "./constants";
import {
	computeSupported,
	contextVersion,
	maxImageUnits,
	maxStorageBindings,
	maxTextureUnits,
	maxVertexAttributes,
	timerSupported,
	vertexStorageBlocks,
} from "./context";
import { formatInfo } from "./conv";
import {
	indirectFeatureBits, lacksColorBufferFloat, profileFeatureBits, readFloatTargets,
} from "./profile";
import { oglGetInteger, oglGetInteger64, oglGetIntegeri } from "./glCalls";

const UNIFORM_OFFSET_ALIGNMENT = 256;
const STORAGE_OFFSET_ALIGNMENT = 256;

let deviceFeatures: GPUSupportedFeatures = { bits: 0 };

export function readFeatures(): void {
	readFloatTargets(contextVersion);
	let bits = profileFeatureBits();
	if (timerSupported) { bits |= featureBit("timestamp-query"); }
	if (computeSupported) { bits |= indirectFeatureBits(); }
	deviceFeatures = { bits: bits };
}

export function features(): GPUSupportedFeatures { return deviceFeatures; }

export function formatRenderable(format: GPUTextureFormat): boolean {
	const value: string = format;
	if (value == "bgra8unorm" || value == "bgra8unorm-srgb") { return false; }
	const info = formatInfo(format, "formatRenderable format");
	return !info.integer && !lacksColorBufferFloat(info);
}

export function limits(): GPUSupportedLimits {
	const textureSize = oglGetInteger(GL_MAX_TEXTURE_SIZE);
	const units = Math.min(
		Math.min(oglGetInteger(GL_MAX_TEXTURE_IMAGE_UNITS), maxTextureUnits),
		GPU_MAX_STAGE_BINDINGS,
	);
	const uniformComponents = Math.min(
		oglGetInteger(GL_MAX_VERTEX_UNIFORM_COMPONENTS),
		oglGetInteger(GL_MAX_FRAGMENT_UNIFORM_COMPONENTS),
	);
	let value: GPUSupportedLimits = {
		maxTextureDimension1D: textureSize,
		maxTextureDimension2D: textureSize,
		maxTextureDimension3D: oglGetInteger(GL_MAX_3D_TEXTURE_SIZE),
		maxTextureArrayLayers: oglGetInteger(GL_MAX_ARRAY_TEXTURE_LAYERS),
		maxBindGroups: GPU_RESOURCE_GROUP + 1,
		maxSampledTexturesPerShaderStage: units,
		maxSamplersPerShaderStage: units,
		maxStorageBuffersPerShaderStage: 0,
		maxStorageBuffersInVertexStage: 0,
		maxStorageTexturesPerShaderStage: 0,
		maxUniformBuffersPerShaderStage: GPU_MAX_UNIFORM_BLOCKS,
		maxUniformBufferBindingSize: (uniformComponents as int64) * 4,
		maxStorageBufferBindingSize: 0,
		maxVertexBuffers: GPU_MAX_VERTEX_BUFFERS,
		maxVertexAttributes: maxVertexAttributes,
		maxColorAttachments: Math.min(
			oglGetInteger(GL_MAX_COLOR_ATTACHMENTS),
			GPU_MAX_COLOR_ATTACHMENTS,
		),
		maxComputeWorkgroupSizeX: 0,
		maxComputeWorkgroupSizeY: 0,
		maxComputeWorkgroupSizeZ: 0,
		maxComputeInvocationsPerWorkgroup: 0,
		maxComputeWorkgroupsPerDimension: 0,
		minUniformBufferOffsetAlignment: UNIFORM_OFFSET_ALIGNMENT,
		minStorageBufferOffsetAlignment: STORAGE_OFFSET_ALIGNMENT,
	};
	if (computeSupported) { value.addComputeLimits(); }
	return value;
}

function addComputeLimits(this ref value: GPUSupportedLimits): void {
	value.maxStorageBuffersPerShaderStage = Math.min(
		Math.min(oglGetInteger(GL_MAX_COMPUTE_SHADER_STORAGE_BLOCKS), maxStorageBindings),
		GPU_MAX_STAGE_BINDINGS,
	);
	value.maxStorageTexturesPerShaderStage = Math.min(
		Math.min(oglGetInteger(GL_MAX_COMPUTE_IMAGE_UNIFORMS), maxImageUnits),
		GPU_MAX_STAGE_BINDINGS,
	);
	value.maxStorageBuffersInVertexStage = Math.min(
		vertexStorageBlocks,
		value.maxStorageBuffersPerShaderStage,
	);
	value.maxStorageBufferBindingSize = oglGetInteger64(GL_MAX_SHADER_STORAGE_BLOCK_SIZE);
	value.maxComputeWorkgroupSizeX = oglGetIntegeri(GL_MAX_COMPUTE_WORK_GROUP_SIZE, 0);
	value.maxComputeWorkgroupSizeY = oglGetIntegeri(GL_MAX_COMPUTE_WORK_GROUP_SIZE, 1);
	value.maxComputeWorkgroupSizeZ = oglGetIntegeri(GL_MAX_COMPUTE_WORK_GROUP_SIZE, 2);
	value.maxComputeInvocationsPerWorkgroup = oglGetInteger(GL_MAX_COMPUTE_WORK_GROUP_INVOCATIONS);
	value.maxComputeWorkgroupsPerDimension = Math.min(
		Math.min(
			oglGetIntegeri(GL_MAX_COMPUTE_WORK_GROUP_COUNT, 0),
			oglGetIntegeri(GL_MAX_COMPUTE_WORK_GROUP_COUNT, 1),
		),
		oglGetIntegeri(GL_MAX_COMPUTE_WORK_GROUP_COUNT, 2),
	);
}
