// A handle is a pool id with sokol's encoding (slot index + generation); 0 is invalid.

export struct GPUBuffer { id: uint32; }
export struct GPUTexture { id: uint32; }
export struct GPUTextureView { id: uint32; }
export struct GPUSampler { id: uint32; }
export struct GPUShaderModule { id: uint32; }
export struct GPURenderPipeline { id: uint32; }
export struct GPUComputePipeline { id: uint32; }
export struct GPUBindGroupLayout { id: uint32; }
export struct GPUBindGroup { id: uint32; }
export struct GPUQueue { id: uint32; }
export struct GPUDevice { id: uint32; queue: GPUQueue; }
export struct GPUCommandEncoder { id: uint32; }
export struct GPUCommandBuffer { id: uint32; }
export struct GPURenderPassEncoder { id: uint32; }
export struct GPUComputePassEncoder { id: uint32; }
export struct GPUQuerySet { id: uint32; }
export struct GPUExternalImage { id: int32; }
