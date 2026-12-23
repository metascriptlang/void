import { vulkanAdapterLimit } from "./vulkan.h";

// VULKAN_LIMIT_* of vulkan.h, in its order.
export enum AdapterLimit {
	TextureDimension1D,
	TextureDimension2D,
	TextureDimension3D,
	TextureArrayLayers,
	BindGroups,
	SampledTexturesPerStage,
	SamplersPerStage,
	StorageBuffersPerStage,
	StorageTexturesPerStage,
	UniformBuffersPerStage,
	UniformBufferBindingSize,
	StorageBufferBindingSize,
	VertexBuffers,
	VertexAttributes,
	ColorAttachments,
	WorkgroupSizeX,
	WorkgroupSizeY,
	WorkgroupSizeZ,
	WorkgroupInvocations,
	WorkgroupsPerDimension,
	UniformOffsetAlignment,
	StorageOffsetAlignment,
	NonCoherentAtomSize,
	MemoryAllocationCount,
}

export function adapterLimit(limit: AdapterLimit): int64 {
	return vulkanAdapterLimit(limit as int32);
}
