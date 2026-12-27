import {
	GPUAddressMode,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUCompareFunction,
	GPUCullMode,
	GPUFilterMode,
	GPUFrontFace,
	GPUIndexFormat,
	GPUMipmapFilterMode,
	GPUPrimitiveTopology,
	GPUSamplerBindingType,
	GPUStencilOperation,
	GPUTextureFormat,
	GPUTextureSampleType,
	GPUTextureViewDimension,
	GPUVertexFormat,
	GPUVertexStepMode,
	textureFormatFacts,
} from "../types.ms";
import { attachmentMember } from "../types/stop.ms";
import {
	WGPUAddressMode,
	WGPUBlendFactor,
	WGPUBlendOperation,
	WGPUBufferBindingType,
	WGPUCompareFunction,
	WGPUCullMode,
	WGPUFilterMode,
	WGPUFrontFace,
	WGPUIndexFormat,
	WGPULoadOp,
	WGPUMipmapFilterMode,
	WGPUPrimitiveTopology,
	WGPUSamplerBindingType,
	WGPUStencilOperation,
	WGPUStorageTextureAccess,
	WGPUStoreOp,
	WGPUTextureFormat,
	WGPUTextureSampleType,
	WGPUTextureViewDimension,
	WGPUVertexFormat,
	WGPUVertexStepMode,
} from "./constants";
import { stopOnMember } from "./stop";

@include("webgpu/webgpu.h");
extern const WGPUTextureFormat_R8Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_RG8Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA8Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA8UnormSrgb: WGPUTextureFormat;
extern const WGPUTextureFormat_BGRA8Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_BGRA8UnormSrgb: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA8Uint: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA8Sint: WGPUTextureFormat;
extern const WGPUTextureFormat_R16Float: WGPUTextureFormat;
extern const WGPUTextureFormat_RG16Float: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA16Float: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA16Uint: WGPUTextureFormat;
extern const WGPUTextureFormat_R32Float: WGPUTextureFormat;
extern const WGPUTextureFormat_RG32Float: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA32Float: WGPUTextureFormat;
extern const WGPUTextureFormat_RGBA32Uint: WGPUTextureFormat;
extern const WGPUTextureFormat_R32Uint: WGPUTextureFormat;
extern const WGPUTextureFormat_RGB10A2Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_RG11B10Ufloat: WGPUTextureFormat;
extern const WGPUTextureFormat_Depth16Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_Depth32Float: WGPUTextureFormat;
extern const WGPUTextureFormat_Depth24PlusStencil8: WGPUTextureFormat;
extern const WGPUTextureFormat_BC1RGBAUnorm: WGPUTextureFormat;
extern const WGPUTextureFormat_BC3RGBAUnorm: WGPUTextureFormat;
extern const WGPUTextureFormat_BC4RUnorm: WGPUTextureFormat;
extern const WGPUTextureFormat_BC5RGUnorm: WGPUTextureFormat;
extern const WGPUTextureFormat_BC7RGBAUnorm: WGPUTextureFormat;
extern const WGPUTextureFormat_ETC2RGB8Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_ETC2RGBA8Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_EACR11Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_EACRG11Unorm: WGPUTextureFormat;
extern const WGPUTextureFormat_ASTC4x4Unorm: WGPUTextureFormat;
extern const WGPUCompareFunction_Never: WGPUCompareFunction;
extern const WGPUCompareFunction_Less: WGPUCompareFunction;
extern const WGPUCompareFunction_Equal: WGPUCompareFunction;
extern const WGPUCompareFunction_LessEqual: WGPUCompareFunction;
extern const WGPUCompareFunction_Greater: WGPUCompareFunction;
extern const WGPUCompareFunction_NotEqual: WGPUCompareFunction;
extern const WGPUCompareFunction_GreaterEqual: WGPUCompareFunction;
extern const WGPUCompareFunction_Always: WGPUCompareFunction;
extern const WGPUCullMode_None: WGPUCullMode;
extern const WGPUCullMode_Front: WGPUCullMode;
extern const WGPUCullMode_Back: WGPUCullMode;
extern const WGPUFrontFace_CCW: WGPUFrontFace;
extern const WGPUFrontFace_CW: WGPUFrontFace;
extern const WGPUBlendFactor_Zero: WGPUBlendFactor;
extern const WGPUBlendFactor_One: WGPUBlendFactor;
extern const WGPUBlendFactor_Src: WGPUBlendFactor;
extern const WGPUBlendFactor_OneMinusSrc: WGPUBlendFactor;
extern const WGPUBlendFactor_SrcAlpha: WGPUBlendFactor;
extern const WGPUBlendFactor_OneMinusSrcAlpha: WGPUBlendFactor;
extern const WGPUBlendFactor_Dst: WGPUBlendFactor;
extern const WGPUBlendFactor_OneMinusDst: WGPUBlendFactor;
extern const WGPUBlendFactor_DstAlpha: WGPUBlendFactor;
extern const WGPUBlendFactor_OneMinusDstAlpha: WGPUBlendFactor;
extern const WGPUBlendFactor_SrcAlphaSaturated: WGPUBlendFactor;
extern const WGPUBlendFactor_Constant: WGPUBlendFactor;
extern const WGPUBlendFactor_OneMinusConstant: WGPUBlendFactor;
extern const WGPUBlendOperation_Add: WGPUBlendOperation;
extern const WGPUBlendOperation_Subtract: WGPUBlendOperation;
extern const WGPUBlendOperation_ReverseSubtract: WGPUBlendOperation;
extern const WGPUBlendOperation_Min: WGPUBlendOperation;
extern const WGPUBlendOperation_Max: WGPUBlendOperation;
extern const WGPUVertexFormat_Uint8x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint8x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint8x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint8x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Unorm8x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Unorm8x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Snorm8x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Snorm8x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint16x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint16x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint16x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint16x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Unorm16x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Unorm16x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Snorm16x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Snorm16x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Float16x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Float16x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Float32: WGPUVertexFormat;
extern const WGPUVertexFormat_Float32x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Float32x3: WGPUVertexFormat;
extern const WGPUVertexFormat_Float32x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint32: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint32x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint32x3: WGPUVertexFormat;
extern const WGPUVertexFormat_Uint32x4: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint32: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint32x2: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint32x3: WGPUVertexFormat;
extern const WGPUVertexFormat_Sint32x4: WGPUVertexFormat;
extern const WGPUPrimitiveTopology_PointList: WGPUPrimitiveTopology;
extern const WGPUPrimitiveTopology_LineList: WGPUPrimitiveTopology;
extern const WGPUPrimitiveTopology_LineStrip: WGPUPrimitiveTopology;
extern const WGPUPrimitiveTopology_TriangleList: WGPUPrimitiveTopology;
extern const WGPUPrimitiveTopology_TriangleStrip: WGPUPrimitiveTopology;
extern const WGPUStencilOperation_Keep: WGPUStencilOperation;
extern const WGPUStencilOperation_Zero: WGPUStencilOperation;
extern const WGPUStencilOperation_Replace: WGPUStencilOperation;
extern const WGPUStencilOperation_Invert: WGPUStencilOperation;
extern const WGPUStencilOperation_IncrementClamp: WGPUStencilOperation;
extern const WGPUStencilOperation_DecrementClamp: WGPUStencilOperation;
extern const WGPUStencilOperation_IncrementWrap: WGPUStencilOperation;
extern const WGPUStencilOperation_DecrementWrap: WGPUStencilOperation;
extern const WGPUMipmapFilterMode_Nearest: WGPUMipmapFilterMode;
extern const WGPUMipmapFilterMode_Linear: WGPUMipmapFilterMode;
extern const WGPUVertexStepMode_Vertex: WGPUVertexStepMode;
extern const WGPUVertexStepMode_Instance: WGPUVertexStepMode;
extern const WGPUAddressMode_ClampToEdge: WGPUAddressMode;
extern const WGPUAddressMode_Repeat: WGPUAddressMode;
extern const WGPUAddressMode_MirrorRepeat: WGPUAddressMode;
extern const WGPUFilterMode_Nearest: WGPUFilterMode;
extern const WGPUFilterMode_Linear: WGPUFilterMode;
extern const WGPUIndexFormat_Uint16: WGPUIndexFormat;
extern const WGPUIndexFormat_Uint32: WGPUIndexFormat;
extern const WGPULoadOp_Clear: WGPULoadOp;
extern const WGPULoadOp_Load: WGPULoadOp;
extern const WGPUStoreOp_Store: WGPUStoreOp;
extern const WGPUStoreOp_Discard: WGPUStoreOp;
extern const WGPUTextureSampleType_Float: WGPUTextureSampleType;
extern const WGPUTextureSampleType_UnfilterableFloat: WGPUTextureSampleType;
extern const WGPUTextureSampleType_Depth: WGPUTextureSampleType;
extern const WGPUTextureSampleType_Sint: WGPUTextureSampleType;
extern const WGPUTextureSampleType_Uint: WGPUTextureSampleType;
extern const WGPUSamplerBindingType_Filtering: WGPUSamplerBindingType;
extern const WGPUSamplerBindingType_NonFiltering: WGPUSamplerBindingType;
extern const WGPUSamplerBindingType_Comparison: WGPUSamplerBindingType;
extern const WGPUBufferBindingType_Storage: WGPUBufferBindingType;
extern const WGPUBufferBindingType_ReadOnlyStorage: WGPUBufferBindingType;
extern const WGPUStorageTextureAccess_WriteOnly: WGPUStorageTextureAccess;
extern const WGPUStorageTextureAccess_ReadOnly: WGPUStorageTextureAccess;
extern const WGPUStorageTextureAccess_ReadWrite: WGPUStorageTextureAccess;
extern const WGPUTextureViewDimension_2D: WGPUTextureViewDimension;
extern const WGPUTextureViewDimension_2DArray: WGPUTextureViewDimension;
extern const WGPUTextureViewDimension_Cube: WGPUTextureViewDimension;
extern const WGPUTextureViewDimension_CubeArray: WGPUTextureViewDimension;
extern const WGPUTextureViewDimension_3D: WGPUTextureViewDimension;

export struct FormatInfo {
	native: WGPUTextureFormat;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

function nativeFormat(format: GPUTextureFormat): WGPUTextureFormat {
	return match (format) {
		"r8unorm" => WGPUTextureFormat_R8Unorm,
		"rg8unorm" => WGPUTextureFormat_RG8Unorm,
		"rgba8unorm" => WGPUTextureFormat_RGBA8Unorm,
		"rgba8unorm-srgb" => WGPUTextureFormat_RGBA8UnormSrgb,
		"bgra8unorm" => WGPUTextureFormat_BGRA8Unorm,
		"bgra8unorm-srgb" => WGPUTextureFormat_BGRA8UnormSrgb,
		"rgba8uint" => WGPUTextureFormat_RGBA8Uint,
		"rgba8sint" => WGPUTextureFormat_RGBA8Sint,
		"r16float" => WGPUTextureFormat_R16Float,
		"rg16float" => WGPUTextureFormat_RG16Float,
		"rgba16float" => WGPUTextureFormat_RGBA16Float,
		"rgba16uint" => WGPUTextureFormat_RGBA16Uint,
		"r32float" => WGPUTextureFormat_R32Float,
		"rg32float" => WGPUTextureFormat_RG32Float,
		"rgba32float" => WGPUTextureFormat_RGBA32Float,
		"rgba32uint" => WGPUTextureFormat_RGBA32Uint,
		"r32uint" => WGPUTextureFormat_R32Uint,
		"rgb10a2unorm" => WGPUTextureFormat_RGB10A2Unorm,
		"rg11b10ufloat" => WGPUTextureFormat_RG11B10Ufloat,
		"depth16unorm" => WGPUTextureFormat_Depth16Unorm,
		"depth32float" => WGPUTextureFormat_Depth32Float,
		"depth24plus-stencil8" => WGPUTextureFormat_Depth24PlusStencil8,
		"bc1-rgba-unorm" => WGPUTextureFormat_BC1RGBAUnorm,
		"bc3-rgba-unorm" => WGPUTextureFormat_BC3RGBAUnorm,
		"bc4-r-unorm" => WGPUTextureFormat_BC4RUnorm,
		"bc5-rg-unorm" => WGPUTextureFormat_BC5RGUnorm,
		"bc7-rgba-unorm" => WGPUTextureFormat_BC7RGBAUnorm,
		"etc2-rgb8unorm" => WGPUTextureFormat_ETC2RGB8Unorm,
		"etc2-rgba8unorm" => WGPUTextureFormat_ETC2RGBA8Unorm,
		"eac-r11unorm" => WGPUTextureFormat_EACR11Unorm,
		"eac-rg11unorm" => WGPUTextureFormat_EACRG11Unorm,
		"astc-4x4-unorm" => WGPUTextureFormat_ASTC4x4Unorm,
	};
}

export function formatInfo(format: GPUTextureFormat): FormatInfo {
	const facts = textureFormatFacts(format);
	return {
		native: nativeFormat(format),
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
	};
}

export function compareFunction(compare: GPUCompareFunction): WGPUCompareFunction {
	return match (compare) {
		"never" => WGPUCompareFunction_Never,
		"less" => WGPUCompareFunction_Less,
		"equal" => WGPUCompareFunction_Equal,
		"less-equal" => WGPUCompareFunction_LessEqual,
		"greater" => WGPUCompareFunction_Greater,
		"not-equal" => WGPUCompareFunction_NotEqual,
		"greater-equal" => WGPUCompareFunction_GreaterEqual,
		"always" => WGPUCompareFunction_Always,
	};
}

export function cullMode(cull: GPUCullMode): WGPUCullMode {
	return match (cull) {
		"none" => WGPUCullMode_None,
		"front" => WGPUCullMode_Front,
		"back" => WGPUCullMode_Back,
	};
}

export function frontFace(face: GPUFrontFace): WGPUFrontFace {
	return match (face) {
		"ccw" => WGPUFrontFace_CCW,
		"cw" => WGPUFrontFace_CW,
	};
}

export function blendFactor(factor: GPUBlendFactor): WGPUBlendFactor {
	return match (factor) {
		"zero" => WGPUBlendFactor_Zero,
		"one" => WGPUBlendFactor_One,
		"src" => WGPUBlendFactor_Src,
		"one-minus-src" => WGPUBlendFactor_OneMinusSrc,
		"src-alpha" => WGPUBlendFactor_SrcAlpha,
		"one-minus-src-alpha" => WGPUBlendFactor_OneMinusSrcAlpha,
		"dst" => WGPUBlendFactor_Dst,
		"one-minus-dst" => WGPUBlendFactor_OneMinusDst,
		"dst-alpha" => WGPUBlendFactor_DstAlpha,
		"one-minus-dst-alpha" => WGPUBlendFactor_OneMinusDstAlpha,
		"src-alpha-saturated" => WGPUBlendFactor_SrcAlphaSaturated,
		"constant" => WGPUBlendFactor_Constant,
		"one-minus-constant" => WGPUBlendFactor_OneMinusConstant,
	};
}

export function blendOperation(operation: GPUBlendOperation): WGPUBlendOperation {
	return match (operation) {
		"add" => WGPUBlendOperation_Add,
		"subtract" => WGPUBlendOperation_Subtract,
		"reverse-subtract" => WGPUBlendOperation_ReverseSubtract,
		"min" => WGPUBlendOperation_Min,
		"max" => WGPUBlendOperation_Max,
	};
}

export function vertexFormat(format: GPUVertexFormat): WGPUVertexFormat {
	return match (format) {
		"uint8x2" => WGPUVertexFormat_Uint8x2,
		"uint8x4" => WGPUVertexFormat_Uint8x4,
		"sint8x2" => WGPUVertexFormat_Sint8x2,
		"sint8x4" => WGPUVertexFormat_Sint8x4,
		"unorm8x2" => WGPUVertexFormat_Unorm8x2,
		"unorm8x4" => WGPUVertexFormat_Unorm8x4,
		"snorm8x2" => WGPUVertexFormat_Snorm8x2,
		"snorm8x4" => WGPUVertexFormat_Snorm8x4,
		"uint16x2" => WGPUVertexFormat_Uint16x2,
		"uint16x4" => WGPUVertexFormat_Uint16x4,
		"sint16x2" => WGPUVertexFormat_Sint16x2,
		"sint16x4" => WGPUVertexFormat_Sint16x4,
		"unorm16x2" => WGPUVertexFormat_Unorm16x2,
		"unorm16x4" => WGPUVertexFormat_Unorm16x4,
		"snorm16x2" => WGPUVertexFormat_Snorm16x2,
		"snorm16x4" => WGPUVertexFormat_Snorm16x4,
		"float16x2" => WGPUVertexFormat_Float16x2,
		"float16x4" => WGPUVertexFormat_Float16x4,
		"float32" => WGPUVertexFormat_Float32,
		"float32x2" => WGPUVertexFormat_Float32x2,
		"float32x3" => WGPUVertexFormat_Float32x3,
		"float32x4" => WGPUVertexFormat_Float32x4,
		"uint32" => WGPUVertexFormat_Uint32,
		"uint32x2" => WGPUVertexFormat_Uint32x2,
		"uint32x3" => WGPUVertexFormat_Uint32x3,
		"uint32x4" => WGPUVertexFormat_Uint32x4,
		"sint32" => WGPUVertexFormat_Sint32,
		"sint32x2" => WGPUVertexFormat_Sint32x2,
		"sint32x3" => WGPUVertexFormat_Sint32x3,
		"sint32x4" => WGPUVertexFormat_Sint32x4,
	};
}

export function primitiveTopology(topology: GPUPrimitiveTopology): WGPUPrimitiveTopology {
	return match (topology) {
		"point-list" => WGPUPrimitiveTopology_PointList,
		"line-list" => WGPUPrimitiveTopology_LineList,
		"line-strip" => WGPUPrimitiveTopology_LineStrip,
		"triangle-list" => WGPUPrimitiveTopology_TriangleList,
		"triangle-strip" => WGPUPrimitiveTopology_TriangleStrip,
	};
}

export function stencilOperation(operation: GPUStencilOperation): WGPUStencilOperation {
	return match (operation) {
		"keep" => WGPUStencilOperation_Keep,
		"zero" => WGPUStencilOperation_Zero,
		"replace" => WGPUStencilOperation_Replace,
		"invert" => WGPUStencilOperation_Invert,
		"increment-clamp" => WGPUStencilOperation_IncrementClamp,
		"decrement-clamp" => WGPUStencilOperation_DecrementClamp,
		"increment-wrap" => WGPUStencilOperation_IncrementWrap,
		"decrement-wrap" => WGPUStencilOperation_DecrementWrap,
	};
}

export function mipmapFilterMode(filter: GPUMipmapFilterMode): WGPUMipmapFilterMode {
	return match (filter) {
		"nearest" => WGPUMipmapFilterMode_Nearest,
		"linear" => WGPUMipmapFilterMode_Linear,
	};
}

export function stepMode(mode: GPUVertexStepMode): WGPUVertexStepMode {
	return match (mode) {
		"vertex" => WGPUVertexStepMode_Vertex,
		"instance" => WGPUVertexStepMode_Instance,
	};
}

export function addressMode(mode: GPUAddressMode): WGPUAddressMode {
	return match (mode) {
		"clamp-to-edge" => WGPUAddressMode_ClampToEdge,
		"repeat" => WGPUAddressMode_Repeat,
		"mirror-repeat" => WGPUAddressMode_MirrorRepeat,
	};
}

export function filterMode(filter: GPUFilterMode): WGPUFilterMode {
	return match (filter) {
		"nearest" => WGPUFilterMode_Nearest,
		"linear" => WGPUFilterMode_Linear,
	};
}

export function indexFormat(format: GPUIndexFormat): WGPUIndexFormat {
	return match (format) {
		"uint16" => WGPUIndexFormat_Uint16,
		"uint32" => WGPUIndexFormat_Uint32,
	};
}

export function loadOp(op: string | null, index: int32, field: string): WGPULoadOp {
	const name = op ?? "";
	return match (name) {
		"clear" => WGPULoadOp_Clear,
		"load" => WGPULoadOp_Load,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

export function storeOp(op: string | null, index: int32, field: string): WGPUStoreOp {
	const name = op ?? "";
	return match (name) {
		"store" => WGPUStoreOp_Store,
		"discard" => WGPUStoreOp_Discard,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

export function sampleType(sample: GPUTextureSampleType): WGPUTextureSampleType {
	return match (sample) {
		"float" => WGPUTextureSampleType_Float,
		"unfilterable-float" => WGPUTextureSampleType_UnfilterableFloat,
		"depth" => WGPUTextureSampleType_Depth,
		"sint" => WGPUTextureSampleType_Sint,
		"uint" => WGPUTextureSampleType_Uint,
	};
}

export function samplerType(sampler: GPUSamplerBindingType): WGPUSamplerBindingType {
	return match (sampler) {
		"filtering" => WGPUSamplerBindingType_Filtering,
		"non-filtering" => WGPUSamplerBindingType_NonFiltering,
		"comparison" => WGPUSamplerBindingType_Comparison,
	};
}

export function storageBufferType(type: string): WGPUBufferBindingType {
	return match (type) {
		"storage" => WGPUBufferBindingType_Storage,
		"read-only-storage" => WGPUBufferBindingType_ReadOnlyStorage,
		_ => stopOnMember("GPUShaderBinding.bufferType", type),
	};
}

export function storageAccess(access: string): WGPUStorageTextureAccess {
	return match (access) {
		"write-only" => WGPUStorageTextureAccess_WriteOnly,
		"read-only" => WGPUStorageTextureAccess_ReadOnly,
		"read-write" => WGPUStorageTextureAccess_ReadWrite,
		_ => stopOnMember("GPUShaderBinding.storageAccess", access),
	};
}

export function viewDimensionOf(name: GPUTextureViewDimension): WGPUTextureViewDimension {
	return match (name) {
		"2d" => WGPUTextureViewDimension_2D,
		"2d-array" => WGPUTextureViewDimension_2DArray,
		"cube" => WGPUTextureViewDimension_Cube,
		"cube-array" => WGPUTextureViewDimension_CubeArray,
		"3d" => WGPUTextureViewDimension_3D,
	};
}
