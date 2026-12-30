// A fixed array field holds up to the limit Void uses; trailing entries stay zero and are unused.

import {
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
} from "./constants.ms";
import { GPUCpuProgram } from "./cpuStage.ms";
import {
	GPUBindGroupLayout,
	GPUBuffer,
	GPUQuerySet,
	GPUSampler,
	GPUShaderModule,
	GPUTexture,
	GPUTextureView,
} from "./handles.ms";
import {
	GPUAddressMode,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUBufferBindingType,
	GPUCompareFunction,
	GPUCullMode,
	GPUFilterMode,
	GPUFrontFace,
	GPUIndexFormat,
	GPULoadOp,
	GPUMipmapFilterMode,
	GPUPolygonMode,
	GPUPrimitiveTopology,
	GPUQueryType,
	GPUSamplerBindingType,
	GPUShaderBindingKind,
	GPUStencilOperation,
	GPUStorageTextureAccess,
	GPUStoreOp,
	GPUTextureDimension,
	GPUTextureFormat,
	GPUTextureSampleType,
	GPUTextureViewDimension,
	GPUVertexBaseType,
	GPUVertexFormat,
	GPUVertexStepMode,
} from "./names.ms";

export struct GPUColor { r: float64; g: float64; b: float64; a: float64; }
export struct GPUExtent3D { width: int32; height: int32; depthOrArrayLayers: int32; }

export struct GPUBufferDescriptor {
	label: string | null;
	size: int64;
	usage: int32;
	transient: boolean;
}

export struct GPUTextureDescriptor {
	label: string | null;
	size: GPUExtent3D;
	format: GPUTextureFormat;
	usage: int32;
	sampleCount: int32;
	dimension: GPUTextureDimension | null;
	mipLevelCount: int32;
	textureBindingViewDimension: GPUTextureViewDimension | null;
}

export struct GPUTextureViewDescriptor {
	label: string | null;
	dimension: GPUTextureViewDimension | null;
	baseMipLevel: int32;
	mipLevelCount: int32;
	baseArrayLayer: int32;
	arrayLayerCount: int32;
}

export struct GPUSamplerDescriptor {
	label: string | null;
	addressModeU: GPUAddressMode | null;
	addressModeV: GPUAddressMode | null;
	addressModeW: GPUAddressMode | null;
	magFilter: GPUFilterMode | null;
	minFilter: GPUFilterMode | null;
	mipmapFilter: GPUMipmapFilterMode | null;
	lodMinClamp: float32;
	lodMaxClamp: float32;
	compare: GPUCompareFunction | null;
	maxAnisotropy: int32;
}

export struct GPUShaderBinding {
	group: int32;
	binding: int32;
	kind: GPUShaderBindingKind | null;
	visibility: int32;
	size: int32;
	sampleType: GPUTextureSampleType | null;
	samplerType: GPUSamplerBindingType | null;
	bufferType: GPUBufferBindingType | null;
	viewDimension: GPUTextureViewDimension | null;
	multisampled: boolean;
	storageAccess: GPUStorageTextureAccess | null;
	storageFormat: GPUTextureFormat | null;
	nativeSlot: int32;
	nativeName: string | null;
	textureBinding: int32;
}

export struct GPUShaderAttribute {
	location: int32;
	nativeName: string | null;
	semanticIndex: int32;
	// The scalar the vertex stage reads at this location; null leaves the format unchecked, for a
	// descriptor written by hand around shader text that Void does not parse.
	baseType: GPUVertexBaseType | null;
}

export struct GPUShaderModuleDescriptor {
	label: string | null;
	vertexCode: string;
	vertexEntryPoint: string;
	fragmentCode: string;
	fragmentEntryPoint: string;
	computeCode: string;
	computeEntryPoint: string;
	// A stage's precompiled bytes in the backend's native format (DXBC on d3d11), used instead of
	// compiling that stage's code; empty is none. A backend that compiles text stops on a non-empty
	// one.
	vertexBytecode: Vec<uint8>;
	fragmentBytecode: Vec<uint8>;
	computeBytecode: Vec<uint8>;
	// WGSL instance_index and MSL instance_id include firstInstance but HLSL and GLSL count from 0:
	// a draw with firstInstance != 0 on a vertex stage that reads it stops instead of differing per
	// backend.
	readsInstanceIndex: boolean;
	// WGSL vertex_index, GLSL gl_VertexID and MSL vertex_id include firstVertex and baseVertex but
	// HLSL SV_VertexID does not: a draw with either != 0 on a vertex stage that reads it stops
	// instead of differing per backend.
	readsVertexIndex: boolean;
	// Dawn's ShaderModuleCompilationOptions.strictMath: on Metal, safe math (NaN and infinity kept,
	// no reassociation) where the default is relaxed. Read where MSL compiles at load.
	strictMath: boolean;
	workgroupSize: int32[3];
	bindings: Vec<GPUShaderBinding>;
	attributes: GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
	// The stages as functions, which a CPU build (-d:voidCpu) runs where another backend compiles
	// text.
	cpu: GPUCpuProgram;
}

export struct GPUVertexAttribute {
	format: GPUVertexFormat | null;
	offset: int32;
	shaderLocation: int32;
}

export struct GPUVertexBufferLayout {
	arrayStride: int32;
	stepMode: GPUVertexStepMode | null;
	attributes: GPUVertexAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
}

export struct GPUVertexState {
	module: GPUShaderModule;
	buffers: GPUVertexBufferLayout[GPU_MAX_VERTEX_BUFFERS];
}

export struct GPUBlendComponent {
	operation: GPUBlendOperation | null;
	srcFactor: GPUBlendFactor | null;
	dstFactor: GPUBlendFactor | null;
}

export struct GPUBlendState {
	color: GPUBlendComponent;
	alpha: GPUBlendComponent;
}

// `blend` absent is WebGPU's "no blending"; Void marks it with `blendEnabled`, since a
// nullable struct field is a heap carrier.
export struct GPUColorTargetState {
	format: GPUTextureFormat | null;
	blendEnabled: boolean;
	blend: GPUBlendState;
	writeMask: int32 | null;
}

export struct GPUFragmentState {
	module: GPUShaderModule;
	targets: GPUColorTargetState[GPU_MAX_COLOR_ATTACHMENTS];
}

export struct GPUPrimitiveState {
	topology: GPUPrimitiveTopology | null;
	stripIndexFormat: GPUIndexFormat | null;
	frontFace: GPUFrontFace | null;
	cullMode: GPUCullMode | null;
	unclippedDepth: boolean;
	polygonMode: GPUPolygonMode | null;
}

export struct GPUStencilFaceState {
	compare: GPUCompareFunction | null;
	failOp: GPUStencilOperation | null;
	depthFailOp: GPUStencilOperation | null;
	passOp: GPUStencilOperation | null;
}

export struct GPUDepthStencilState {
	format: GPUTextureFormat | null;
	depthWriteEnabled: boolean;
	depthCompare: GPUCompareFunction | null;
	stencilFront: GPUStencilFaceState;
	stencilBack: GPUStencilFaceState;
	stencilReadMask: uint32 | null;
	stencilWriteMask: uint32 | null;
	depthBias: int32;
	depthBiasSlopeScale: float32;
	depthBiasClamp: float32;
}

export struct GPUMultisampleState { count: int32; }

// `depthStencil.format` "" means no depth attachment; `fragment.targets` with no format means
// a depth-only pipeline.
export struct GPURenderPipelineDescriptor {
	label: string | null;
	vertex: GPUVertexState;
	primitive: GPUPrimitiveState;
	depthStencil: GPUDepthStencilState;
	multisample: GPUMultisampleState;
	fragment: GPUFragmentState;
	// askRenderPipeline's ticket for this same descriptor, 0 when nothing asked: a backend that
	// kept what the ticket compiled hands it over.
	asked: int32;
}

export struct GPUProgrammableStage {
	module: GPUShaderModule;
	entryPoint: string;
}

export struct GPUComputePipelineDescriptor {
	label: string | null;
	compute: GPUProgrammableStage;
}

// `querySet` 0 means no timestamps; an index of GPU_NO_QUERY_INDEX skips that end of the pass.
export struct GPUPassTimestampWrites {
	querySet: GPUQuerySet;
	beginningOfPassWriteIndex: int32;
	endOfPassWriteIndex: int32;
}

export struct GPUComputePassDescriptor {
	label: string | null;
	timestampWrites: GPUPassTimestampWrites;
}

export struct GPUQuerySetDescriptor {
	label: string | null;
	type: GPUQueryType | null;
	count: int32;
}

export struct GPUBindGroupEntry {
	binding: int32;
	buffer: GPUBuffer;
	offset: int64;
	size: int64;
	textureView: GPUTextureView;
	sampler: GPUSampler;
}

export struct GPUBindGroupDescriptor {
	label: string | null;
	layout: GPUBindGroupLayout;
	entries: GPUBindGroupEntry[GPU_MAX_BIND_GROUP_ENTRIES];
}

export struct GPURenderPassColorAttachment {
	view: GPUTextureView;
	resolveTarget: GPUTextureView;
	clearValue: GPUColor;
	loadOp: GPULoadOp | null;
	storeOp: GPUStoreOp | null;
	depthSlice: int32;
}

export struct GPURenderPassDepthStencilAttachment {
	view: GPUTextureView;
	depthClearValue: float32;
	depthLoadOp: GPULoadOp | null;
	depthStoreOp: GPUStoreOp | null;
	stencilClearValue: uint32;
	stencilLoadOp: GPULoadOp | null;
	stencilStoreOp: GPUStoreOp | null;
}

export struct GPURenderPassDescriptor {
	label: string | null;
	colorAttachments: GPURenderPassColorAttachment[GPU_MAX_COLOR_ATTACHMENTS];
	depthStencilAttachment: GPURenderPassDepthStencilAttachment;
	timestampWrites: GPUPassTimestampWrites;
	occlusionQuerySet: GPUQuerySet;
}

export struct GPUOrigin3D { x: int32; y: int32; z: int32; }
export struct GPUTexelCopyTextureInfo { texture: GPUTexture; mipLevel: int32; origin: GPUOrigin3D; }
export struct GPUTexelCopyBufferLayout { offset: int64; bytesPerRow: int32; rowsPerImage: int32; }
export struct GPUTexelCopyBufferInfo {
	buffer: GPUBuffer;
	offset: int64;
	bytesPerRow: int32;
	rowsPerImage: int32;
}
