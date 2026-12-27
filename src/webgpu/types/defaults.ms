import {
	GPUAddressMode,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUCompareFunction,
	GPUCullMode,
	GPUFilterMode,
	GPUFrontFace,
	GPUPrimitiveTopology,
	GPUStencilOperation,
	GPUTextureSampleType,
	GPUTextureViewDimension,
	GPUVertexStepMode,
} from "./names.ms";

// What WebGPU reads for a descriptor member the author leaves out.
export const DEFAULT_ADDRESS_MODE: GPUAddressMode = "clamp-to-edge";
export const DEFAULT_BLEND_OPERATION: GPUBlendOperation = "add";
export const DEFAULT_COMPARE: GPUCompareFunction = "always";
export const DEFAULT_CULL_MODE: GPUCullMode = "none";
export const DEFAULT_DESTINATION_FACTOR: GPUBlendFactor = "zero";
export const DEFAULT_FILTER: GPUFilterMode = "nearest";
export const DEFAULT_FRONT_FACE: GPUFrontFace = "ccw";
export const DEFAULT_SAMPLE_TYPE: GPUTextureSampleType = "float";
export const DEFAULT_SOURCE_FACTOR: GPUBlendFactor = "one";
export const DEFAULT_STENCIL_OPERATION: GPUStencilOperation = "keep";
export const DEFAULT_STEP_MODE: GPUVertexStepMode = "vertex";
export const DEFAULT_TOPOLOGY: GPUPrimitiveTopology = "triangle-list";
export const DEFAULT_VIEW_DIMENSION: GPUTextureViewDimension = "2d";
