import { dx12AdapterDescribe, dx12FormatSupport, dx12TimestampFrequency } from "../d3d12.h";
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
import { formatInfo } from "../conv.ms";
import { DX12_OK } from "../frame.ms";
import { adapter, commanded, device, opened, queue } from "./device.ms";

@include("d3d12.h");
extern const MAX_TEXTURE_DIMENSION_1D: int32 from "D3D12_REQ_TEXTURE1D_U_DIMENSION";
extern const MAX_TEXTURE_DIMENSION_2D: int32 from "D3D12_REQ_TEXTURE2D_U_OR_V_DIMENSION";
extern const MAX_TEXTURE_DIMENSION_3D: int32 from "D3D12_REQ_TEXTURE3D_U_V_OR_W_DIMENSION";
extern const MAX_TEXTURE_ARRAY_LAYERS: int32 from "D3D12_REQ_TEXTURE2D_ARRAY_AXIS_DIMENSION";
const MAX_STAGE_SHADER_RESOURCES = 128;
const MAX_STAGE_SAMPLERS = 16;
const MAX_STAGE_UNORDERED_ACCESS_VIEWS = 8;
const MAX_ROOT_CONSTANT_BUFFERS = 8;
const MAX_UNIFORM_BUFFER_BINDING_SIZE: int64 = 65536;
// D3D12 documents no limit: Dawn assumes 2 GiB, and 2^28 on a Qualcomm adapter, whose raw buffers
// address no more (PhysicalDeviceD3D12.cpp:427-435 @da6952f30, which spares Adreno 8xx).
const MAX_STORAGE_BUFFER_BINDING_SIZE: int64 = 2147483648;
const QUALCOMM_STORAGE_BUFFER_BINDING_SIZE: int64 = 268435456;
const QUALCOMM_ACPI: uint32 = 0x4D4F4351;
extern const MAX_WORKGROUP_SIZE_X: int32 from "D3D12_CS_THREAD_GROUP_MAX_X";
extern const MAX_WORKGROUP_SIZE_Y: int32 from "D3D12_CS_THREAD_GROUP_MAX_Y";
extern const MAX_WORKGROUP_SIZE_Z: int32 from "D3D12_CS_THREAD_GROUP_MAX_Z";
extern const MAX_WORKGROUP_INVOCATIONS: int32 from "D3D12_CS_THREAD_GROUP_MAX_THREADS_PER_GROUP";
extern const MAX_DISPATCH_GROUPS: int32 from "D3D12_CS_DISPATCH_MAX_THREAD_GROUPS_PER_DIMENSION";
extern const UNIFORM_OFFSET_ALIGNMENT: int32 from "D3D12_CONSTANT_BUFFER_DATA_PLACEMENT_ALIGNMENT";
const STORAGE_OFFSET_ALIGNMENT = 256;
extern const FORMAT_SUPPORT1_RENDER_TARGET: uint32 from "D3D12_FORMAT_SUPPORT1_RENDER_TARGET";
extern const FORMAT_SUPPORT1_BLENDABLE: uint32 from "D3D12_FORMAT_SUPPORT1_BLENDABLE";
extern const FORMAT_SUPPORT1_DEPTH_STENCIL: uint32 from "D3D12_FORMAT_SUPPORT1_DEPTH_STENCIL";
extern const FORMAT_SUPPORT1_SHADER_SAMPLE: uint32 from "D3D12_FORMAT_SUPPORT1_SHADER_SAMPLE";

export function limits(): GPUSupportedLimits {
	let vendorId: uint32 = 0;
	let deviceId: uint32 = 0;
	commanded(dx12AdapterDescribe(adapter, vendorId, deviceId));
	return {
		maxTextureDimension1D: MAX_TEXTURE_DIMENSION_1D,
		maxTextureDimension2D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension3D: MAX_TEXTURE_DIMENSION_3D,
		maxTextureArrayLayers: MAX_TEXTURE_ARRAY_LAYERS,
		maxBindGroups: GPU_RESOURCE_GROUP + 1,
		maxSampledTexturesPerShaderStage: Math.min(
			MAX_STAGE_SHADER_RESOURCES,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxSamplersPerShaderStage: Math.min(MAX_STAGE_SAMPLERS, GPU_MAX_STAGE_BINDINGS),
		maxStorageBuffersPerShaderStage: Math.min(
			MAX_STAGE_UNORDERED_ACCESS_VIEWS,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxStorageBuffersInVertexStage: Math.min(
			MAX_STAGE_UNORDERED_ACCESS_VIEWS,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxStorageTexturesPerShaderStage: Math.min(
			MAX_STAGE_UNORDERED_ACCESS_VIEWS,
			GPU_MAX_STAGE_BINDINGS,
		),
		maxUniformBuffersPerShaderStage: Math.min(
			MAX_ROOT_CONSTANT_BUFFERS,
			GPU_MAX_UNIFORM_BLOCKS,
		),
		maxUniformBufferBindingSize: MAX_UNIFORM_BUFFER_BINDING_SIZE,
		maxStorageBufferBindingSize: vendorId == QUALCOMM_ACPI
			? QUALCOMM_STORAGE_BUFFER_BINDING_SIZE
			: MAX_STORAGE_BUFFER_BINDING_SIZE,
		maxVertexBuffers: GPU_MAX_VERTEX_BUFFERS,
		maxVertexAttributes: GPU_MAX_VERTEX_ATTRIBUTES,
		maxColorAttachments: GPU_MAX_COLOR_ATTACHMENTS,
		maxComputeWorkgroupSizeX: MAX_WORKGROUP_SIZE_X,
		maxComputeWorkgroupSizeY: MAX_WORKGROUP_SIZE_Y,
		maxComputeWorkgroupSizeZ: MAX_WORKGROUP_SIZE_Z,
		maxComputeInvocationsPerWorkgroup: MAX_WORKGROUP_INVOCATIONS,
		maxComputeWorkgroupsPerDimension: MAX_DISPATCH_GROUPS,
		minUniformBufferOffsetAlignment: UNIFORM_OFFSET_ALIGNMENT,
		minStorageBufferOffsetAlignment: STORAGE_OFFSET_ALIGNMENT,
	};
}

function formatSupport(format: int32): uint32 {
	opened("formatSupport");
	let support1: uint32 = 0;
	let support2: uint32 = 0;
	commanded(dx12FormatSupport(device, format, support1, support2));
	return support1;
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	const info = formatInfo(format);
	if (info.depth) {
		return (formatSupport(info.depthStencil) & FORMAT_SUPPORT1_DEPTH_STENCIL) != 0;
	}
	return (formatSupport(info.renderTarget) & FORMAT_SUPPORT1_RENDER_TARGET) != 0;
}

function sampledSupport(format: GPUTextureFormat): uint32 {
	return formatSupport(formatInfo(format).shaderResource);
}

export function features(): GPUSupportedFeatures {
	opened("features");
	let bits: uint32 = 0;
	let frequency: uint64 = 0;
	if (dx12TimestampFrequency(queue, frequency) == DX12_OK) {
		bits |= featureBit("timestamp-query");
	}
	const float32 = sampledSupport("r32float") &
		sampledSupport("rg32float") &
		sampledSupport("rgba32float");
	if ((float32 & FORMAT_SUPPORT1_SHADER_SAMPLE) != 0) {
		bits |= featureBit("float32-filterable");
	}
	if ((float32 & FORMAT_SUPPORT1_BLENDABLE) != 0) { bits |= featureBit("float32-blendable"); }
	if ((sampledSupport("rg11b10ufloat") & FORMAT_SUPPORT1_RENDER_TARGET) != 0) {
		bits |= featureBit("rg11b10ufloat-renderable");
	}
	bits |= featureBit("indirect-first-instance");
	bits |= featureBit("depth-clip-control");
	bits |= featureBit("polygon-mode-line");
	bits |= featureBit("texture-compression-bc");
	return { bits: bits };
}
