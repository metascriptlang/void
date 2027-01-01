import { GPUBackend, GPUFeatureName, GPUTextureFormat } from "./names.ms";

export struct GPUSupportedLimits {
	maxTextureDimension1D: int32;
	maxTextureDimension2D: int32;
	maxTextureDimension3D: int32;
	maxTextureArrayLayers: int32;
	maxBindGroups: int32;
	maxSampledTexturesPerShaderStage: int32;
	maxSamplersPerShaderStage: int32;
	maxStorageBuffersPerShaderStage: int32;
	maxStorageBuffersInVertexStage: int32;
	maxStorageTexturesPerShaderStage: int32;
	maxUniformBuffersPerShaderStage: int32;
	maxUniformBufferBindingSize: int64;
	maxStorageBufferBindingSize: int64;
	maxVertexBuffers: int32;
	maxVertexAttributes: int32;
	maxColorAttachments: int32;
	maxComputeWorkgroupSizeX: int32;
	maxComputeWorkgroupSizeY: int32;
	maxComputeWorkgroupSizeZ: int32;
	maxComputeInvocationsPerWorkgroup: int32;
	maxComputeWorkgroupsPerDimension: int32;
	minUniformBufferOffsetAlignment: int32;
	minStorageBufferOffsetAlignment: int32;
}

export struct GPUSupportedFeatures { bits: uint32; }

export function featureBit(name: GPUFeatureName): uint32 {
	return match (name) {
		"timestamp-query" => 0x1,
		"texture-compression-bc" => 0x2,
		"texture-compression-etc2" => 0x4,
		"texture-compression-astc" => 0x8,
		"depth32float-stencil8" => 0x10,
		"depth-clip-control" => 0x20,
		"float32-filterable" => 0x40,
		"float32-blendable" => 0x80,
		"rg11b10ufloat-renderable" => 0x100,
		"bgra8unorm-storage" => 0x200,
		"indirect-first-instance" => 0x400,
		"shader-f16" => 0x800,
		"dual-source-blending" => 0x1000,
		"polygon-mode-line" => 0x2000,
	};
}

// What sokol's sg_query_features/limits/stats answered for Void (inventory E).
export struct GPUAdapterInfo {
	backend: GPUBackend;
	originTopLeft: boolean;
	// WebGPU GPUAdapterInfo.device, from what Dawn reads: MTLDevice.name, GL_RENDERER,
	// VkPhysicalDeviceProperties.deviceName, DXGI_ADAPTER_DESC.Description; "" with no device open.
	device: string;
	// WebGPU GPUAdapterInfo.isFallbackAdapter: the device runs on the CPU, by what Dawn and wgpu
	// read: DXGI's software flag or the Basic Render Driver's ids, Vulkan's CPU device type,
	// GL_RENDERER's name.
	isFallbackAdapter: boolean;
}

// The swapchain the platform hands over at setup: WebGPU's canvas configuration, with the depth
// attachment and sample count Void's window adds (sokol's sg_environment defaults).
export struct GPUCanvasConfiguration {
	format: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
}

// Void's own queries, answered from the pools as sokol's sg_query_*_state and sg_query_stats do.
export struct GPULiveCounts {
	buffers: int32;
	textures: int32;
	views: int32;
	samplers: int32;
	shaderModules: int32;
	pipelines: int32;
}

@inline export function has(this self: GPUSupportedFeatures, name: GPUFeatureName): boolean {
	return (self.bits & featureBit(name)) != 0;
}
