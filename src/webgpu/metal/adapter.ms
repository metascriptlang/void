import { giveUpPipelines } from "./pipeline";
import {
	GPUAdapterInfo,
	GPUDevice,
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
} from "../types.ms";
import { cachedCanvas } from "../validate.ms";
import { resetBound } from "./bound";
import { checkMirroredConstants } from "./constantsCheck";
import { formatInfo } from "./conv";
import { device, holdDevice, releaseDevice } from "./device";
import { FRAMES_IN_FLIGHT, commitFrame, dropCommands } from "./frame";
import { MAX_STAGE_UNIFORM_BUFFERS } from "./shader";
import { MAX_STAGE_SAMPLERS, MAX_STAGE_TEXTURES } from "./stageBinds";
import { releaseStaging } from "./staging";
import { stop, stopOnMember } from "./stop";
import {
	mtlDeviceName,
	mtlForgetSubmitted,
	mtlFrameSemaphoreCreate,
	mtlFrameSemaphoreWaitAll,
	mtlMaxBufferLength,
	mtlMaxThreadsPerThreadgroup,
	mtlReleaseAllPending,
	mtlSupportsAstc,
	mtlSupportsBc,
	mtlSupportsDepthClipControl,
	mtlSupportsEtc2,
	mtlSupportsFloat32Filtering,
	mtlSupportsIndirectBaseInstance,
	mtlSupportsPolygonModeLine,
	mtlSupportsRg11b10Render,
	mtlSupportsSampleCount,
	mtlSupportsTimestamps,
} from "./metal.h";

export const BACKEND = "metal";

export struct NativeEnvironment {
	device: Ptr<void> | null;
	context: Ptr<void> | null;
	colorFormat: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
}

const UNIFORM_OFFSET_ALIGNMENT = 256;
const STORAGE_OFFSET_ALIGNMENT = 32;
const MAX_DISPATCH_GROUPS = 65535;
const MAX_TEXTURE_DIMENSION_2D = 16384;
const MAX_TEXTURE_DIMENSION_3D = 2048;
const MAX_TEXTURE_ARRAY_LAYERS = 2048;

export function beginUse(): void {}

export function endUse(): void {}

let deviceName: string = "";

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device === null) { stop("requestDevice needs the native MTLDevice"); }
	checkMirroredConstants();
	holdDevice(environment.device);
	deviceName = mtlDeviceName(device) as string;
	mtlFrameSemaphoreCreate(FRAMES_IN_FLIGHT);
	dropCommands();
	resetBound();
	const sampleCount = cachedCanvas().sampleCount;
	if (mtlSupportsSampleCount(device, sampleCount) == 0) {
		stopOnMember("NativeEnvironment.sampleCount", `${sampleCount}`);
	}
	return { id: 1, queue: { id: 1 } };
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	formatInfo(format, "formatRenderable format");
	return true;
}

export function shutdown(): void {
	deviceName = "";
	commitFrame();
	mtlFrameSemaphoreWaitAll();
	mtlForgetSubmitted();
	releaseStaging();
	mtlReleaseAllPending();
	giveUpPipelines();
	releaseDevice();
}

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "metal",
		originTopLeft: true,
		device: deviceName,
		isFallbackAdapter: false,
	};
}

export function limits(): GPUSupportedLimits {
	const maxBuffer = mtlMaxBufferLength(device);
	const threadsX = mtlMaxThreadsPerThreadgroup(device, 0);
	return {
		maxTextureDimension1D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension2D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension3D: MAX_TEXTURE_DIMENSION_3D,
		maxTextureArrayLayers: MAX_TEXTURE_ARRAY_LAYERS,
		maxBindGroups: GPU_RESOURCE_GROUP + 1,
		maxSampledTexturesPerShaderStage: Math.min(MAX_STAGE_TEXTURES, GPU_MAX_STAGE_BINDINGS),
		maxSamplersPerShaderStage: Math.min(MAX_STAGE_SAMPLERS, GPU_MAX_STAGE_BINDINGS),
		maxStorageBuffersPerShaderStage: GPU_MAX_STAGE_BINDINGS,
		maxStorageBuffersInVertexStage: GPU_MAX_STAGE_BINDINGS,
		maxStorageTexturesPerShaderStage: GPU_MAX_STAGE_BINDINGS,
		maxUniformBuffersPerShaderStage: Math.min(
			MAX_STAGE_UNIFORM_BUFFERS,
			GPU_MAX_UNIFORM_BLOCKS,
		),
		maxUniformBufferBindingSize: maxBuffer,
		maxStorageBufferBindingSize: maxBuffer,
		maxVertexBuffers: GPU_MAX_VERTEX_BUFFERS,
		maxVertexAttributes: GPU_MAX_VERTEX_ATTRIBUTES,
		maxColorAttachments: GPU_MAX_COLOR_ATTACHMENTS,
		maxComputeWorkgroupSizeX: threadsX,
		maxComputeWorkgroupSizeY: mtlMaxThreadsPerThreadgroup(device, 1),
		maxComputeWorkgroupSizeZ: mtlMaxThreadsPerThreadgroup(device, 2),
		maxComputeInvocationsPerWorkgroup: threadsX,
		maxComputeWorkgroupsPerDimension: MAX_DISPATCH_GROUPS,
		minUniformBufferOffsetAlignment: UNIFORM_OFFSET_ALIGNMENT,
		minStorageBufferOffsetAlignment: STORAGE_OFFSET_ALIGNMENT,
	};
}

export function features(): GPUSupportedFeatures {
	let bits: uint32 = featureBit("float32-blendable");
	if (mtlSupportsTimestamps(device) == 1) { bits |= featureBit("timestamp-query"); }
	if (mtlSupportsFloat32Filtering(device) == 1) { bits |= featureBit("float32-filterable"); }
	if (mtlSupportsRg11b10Render(device) == 1) { bits |= featureBit("rg11b10ufloat-renderable"); }
	if (mtlSupportsIndirectBaseInstance(device) == 1) {
		bits |= featureBit("indirect-first-instance");
	}
	if (mtlSupportsDepthClipControl(device) == 1) { bits |= featureBit("depth-clip-control"); }
	if (mtlSupportsPolygonModeLine(device) == 1) { bits |= featureBit("polygon-mode-line"); }
	if (mtlSupportsBc(device) == 1) { bits |= featureBit("texture-compression-bc"); }
	if (mtlSupportsEtc2(device) == 1) { bits |= featureBit("texture-compression-etc2"); }
	if (mtlSupportsAstc(device) == 1) { bits |= featureBit("texture-compression-astc"); }
	return { bits: bits };
}
