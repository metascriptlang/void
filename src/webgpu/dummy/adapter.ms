import {
	GPUAdapterInfo,
	GPUDevice,
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUTextureFormat,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	featureBit,
} from "../types.ms";
import { NativeEnvironment } from "../types/nativeHandles.ms";
import { cachedCanvas } from "../validate.ms";
import { formatInfo } from "./conv";
import { resetPasses } from "./pass";
import { resetTicks } from "./query";
import {
	MAX_STAGE_SAMPLERS,
	MAX_STAGE_STORAGE_BUFFERS,
	MAX_STAGE_STORAGE_TEXTURES,
	MAX_STAGE_TEXTURES,
} from "./shader";
import { stopOnMember } from "./stop";

const UNIFORM_OFFSET_ALIGNMENT = 256;
const STORAGE_OFFSET_ALIGNMENT = 256;
const MAX_TEXTURE_DIMENSION_2D = 16384;
const MAX_TEXTURE_DIMENSION_3D = 1024;
const MAX_TEXTURE_ARRAY_LAYERS = 1024;
const MAX_UNIFORM_BUFFER_BINDING_SIZE: int64 = 65536;
const MAX_STORAGE_BUFFER_BINDING_SIZE: int64 = 134217728;
const MAX_WORKGROUP_SIZE_XY = 256;
const MAX_WORKGROUP_SIZE_Z = 64;
const MAX_WORKGROUP_INVOCATIONS = 256;
const MAX_DISPATCH_GROUPS = 65535;
export const BACKEND = "dummy";

export function beginUse(): void {}
export function endUse(): void {}

export function setup(environment: NativeEnvironment): GPUDevice {
	resetTicks();
	resetPasses();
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

export function shutdown(): void {}

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "dummy",
		originTopLeft: true,
		depthZeroToOne: true,
		device: "",
		isFallbackAdapter: false,
	};
}

let vertexStorage: int32 = MAX_STAGE_STORAGE_BUFFERS;

// The storage buffers a vertex stage of the next device reads: 0 as on GLES 3.0 and WebGL2.
export function limitVertexStorage(count: int32): void { vertexStorage = count; }

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension2D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension3D: MAX_TEXTURE_DIMENSION_3D,
		maxTextureArrayLayers: MAX_TEXTURE_ARRAY_LAYERS,
		maxBindGroups: GPU_RESOURCE_GROUP + 1,
		maxSampledTexturesPerShaderStage: MAX_STAGE_TEXTURES,
		maxSamplersPerShaderStage: MAX_STAGE_SAMPLERS,
		maxStorageBuffersPerShaderStage: MAX_STAGE_STORAGE_BUFFERS,
		maxStorageBuffersInVertexStage: vertexStorage,
		maxStorageTexturesPerShaderStage: MAX_STAGE_STORAGE_TEXTURES,
		maxUniformBuffersPerShaderStage: GPU_MAX_UNIFORM_BLOCKS,
		maxUniformBufferBindingSize: MAX_UNIFORM_BUFFER_BINDING_SIZE,
		maxStorageBufferBindingSize: MAX_STORAGE_BUFFER_BINDING_SIZE,
		maxVertexBuffers: GPU_MAX_VERTEX_BUFFERS,
		maxVertexAttributes: GPU_MAX_VERTEX_ATTRIBUTES,
		maxColorAttachments: GPU_MAX_COLOR_ATTACHMENTS,
		maxComputeWorkgroupSizeX: MAX_WORKGROUP_SIZE_XY,
		maxComputeWorkgroupSizeY: MAX_WORKGROUP_SIZE_XY,
		maxComputeWorkgroupSizeZ: MAX_WORKGROUP_SIZE_Z,
		maxComputeInvocationsPerWorkgroup: MAX_WORKGROUP_INVOCATIONS,
		maxComputeWorkgroupsPerDimension: MAX_DISPATCH_GROUPS,
		minUniformBufferOffsetAlignment: UNIFORM_OFFSET_ALIGNMENT,
		minStorageBufferOffsetAlignment: STORAGE_OFFSET_ALIGNMENT,
	};
}

export function features(): GPUSupportedFeatures {
	const bits = featureBit("timestamp-query")
		| featureBit("float32-filterable")
		| featureBit("float32-blendable")
		| featureBit("rg11b10ufloat-renderable")
		| featureBit("indirect-first-instance")
		| featureBit("depth-clip-control")
		| featureBit("polygon-mode-line")
		| featureBit("texture-compression-bc")
		| featureBit("texture-compression-etc2")
		| featureBit("texture-compression-astc");
	return { bits: bits };
}
