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

export struct FormatInfo {
	native: WGPUTextureFormat;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

function nativeFormat(format: GPUTextureFormat): WGPUTextureFormat {
	return match (format) {
		"r8unorm" => WGPUTextureFormat.R8Unorm,
		"rg8unorm" => WGPUTextureFormat.RG8Unorm,
		"rgba8unorm" => WGPUTextureFormat.RGBA8Unorm,
		"rgba8unorm-srgb" => WGPUTextureFormat.RGBA8UnormSrgb,
		"bgra8unorm" => WGPUTextureFormat.BGRA8Unorm,
		"bgra8unorm-srgb" => WGPUTextureFormat.BGRA8UnormSrgb,
		"rgba8uint" => WGPUTextureFormat.RGBA8Uint,
		"rgba8sint" => WGPUTextureFormat.RGBA8Sint,
		"r16float" => WGPUTextureFormat.R16Float,
		"rg16float" => WGPUTextureFormat.RG16Float,
		"rgba16float" => WGPUTextureFormat.RGBA16Float,
		"rgba16uint" => WGPUTextureFormat.RGBA16Uint,
		"r32float" => WGPUTextureFormat.R32Float,
		"rg32float" => WGPUTextureFormat.RG32Float,
		"rgba32float" => WGPUTextureFormat.RGBA32Float,
		"rgba32uint" => WGPUTextureFormat.RGBA32Uint,
		"r32uint" => WGPUTextureFormat.R32Uint,
		"rgb10a2unorm" => WGPUTextureFormat.RGB10A2Unorm,
		"rg11b10ufloat" => WGPUTextureFormat.RG11B10Ufloat,
		"depth16unorm" => WGPUTextureFormat.Depth16Unorm,
		"depth32float" => WGPUTextureFormat.Depth32Float,
		"depth24plus-stencil8" => WGPUTextureFormat.Depth24PlusStencil8,
		"bc1-rgba-unorm" => WGPUTextureFormat.BC1RGBAUnorm,
		"bc3-rgba-unorm" => WGPUTextureFormat.BC3RGBAUnorm,
		"bc4-r-unorm" => WGPUTextureFormat.BC4RUnorm,
		"bc5-rg-unorm" => WGPUTextureFormat.BC5RGUnorm,
		"bc7-rgba-unorm" => WGPUTextureFormat.BC7RGBAUnorm,
		"etc2-rgb8unorm" => WGPUTextureFormat.ETC2RGB8Unorm,
		"etc2-rgba8unorm" => WGPUTextureFormat.ETC2RGBA8Unorm,
		"eac-r11unorm" => WGPUTextureFormat.EACR11Unorm,
		"eac-rg11unorm" => WGPUTextureFormat.EACRG11Unorm,
		"astc-4x4-unorm" => WGPUTextureFormat.ASTC4x4Unorm,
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
		"never" => WGPUCompareFunction.Never,
		"less" => WGPUCompareFunction.Less,
		"equal" => WGPUCompareFunction.Equal,
		"less-equal" => WGPUCompareFunction.LessEqual,
		"greater" => WGPUCompareFunction.Greater,
		"not-equal" => WGPUCompareFunction.NotEqual,
		"greater-equal" => WGPUCompareFunction.GreaterEqual,
		"always" => WGPUCompareFunction.Always,
	};
}

export function cullMode(cull: GPUCullMode): WGPUCullMode {
	return match (cull) {
		"none" => WGPUCullMode.None,
		"front" => WGPUCullMode.Front,
		"back" => WGPUCullMode.Back,
	};
}

export function frontFace(face: GPUFrontFace): WGPUFrontFace {
	return match (face) {
		"ccw" => WGPUFrontFace.CCW,
		"cw" => WGPUFrontFace.CW,
	};
}

export function blendFactor(factor: GPUBlendFactor): WGPUBlendFactor {
	return match (factor) {
		"zero" => WGPUBlendFactor.Zero,
		"one" => WGPUBlendFactor.One,
		"src" => WGPUBlendFactor.Src,
		"one-minus-src" => WGPUBlendFactor.OneMinusSrc,
		"src-alpha" => WGPUBlendFactor.SrcAlpha,
		"one-minus-src-alpha" => WGPUBlendFactor.OneMinusSrcAlpha,
		"dst" => WGPUBlendFactor.Dst,
		"one-minus-dst" => WGPUBlendFactor.OneMinusDst,
		"dst-alpha" => WGPUBlendFactor.DstAlpha,
		"one-minus-dst-alpha" => WGPUBlendFactor.OneMinusDstAlpha,
		"src-alpha-saturated" => WGPUBlendFactor.SrcAlphaSaturated,
		"constant" => WGPUBlendFactor.Constant,
		"one-minus-constant" => WGPUBlendFactor.OneMinusConstant,
	};
}

export function blendOperation(operation: GPUBlendOperation): WGPUBlendOperation {
	return match (operation) {
		"add" => WGPUBlendOperation.Add,
		"subtract" => WGPUBlendOperation.Subtract,
		"reverse-subtract" => WGPUBlendOperation.ReverseSubtract,
		"min" => WGPUBlendOperation.Min,
		"max" => WGPUBlendOperation.Max,
	};
}

export function vertexFormat(format: GPUVertexFormat): WGPUVertexFormat {
	return match (format) {
		"uint8x2" => WGPUVertexFormat.Uint8x2,
		"uint8x4" => WGPUVertexFormat.Uint8x4,
		"sint8x2" => WGPUVertexFormat.Sint8x2,
		"sint8x4" => WGPUVertexFormat.Sint8x4,
		"unorm8x2" => WGPUVertexFormat.Unorm8x2,
		"unorm8x4" => WGPUVertexFormat.Unorm8x4,
		"snorm8x2" => WGPUVertexFormat.Snorm8x2,
		"snorm8x4" => WGPUVertexFormat.Snorm8x4,
		"uint16x2" => WGPUVertexFormat.Uint16x2,
		"uint16x4" => WGPUVertexFormat.Uint16x4,
		"sint16x2" => WGPUVertexFormat.Sint16x2,
		"sint16x4" => WGPUVertexFormat.Sint16x4,
		"unorm16x2" => WGPUVertexFormat.Unorm16x2,
		"unorm16x4" => WGPUVertexFormat.Unorm16x4,
		"snorm16x2" => WGPUVertexFormat.Snorm16x2,
		"snorm16x4" => WGPUVertexFormat.Snorm16x4,
		"float16x2" => WGPUVertexFormat.Float16x2,
		"float16x4" => WGPUVertexFormat.Float16x4,
		"float32" => WGPUVertexFormat.Float32,
		"float32x2" => WGPUVertexFormat.Float32x2,
		"float32x3" => WGPUVertexFormat.Float32x3,
		"float32x4" => WGPUVertexFormat.Float32x4,
		"uint32" => WGPUVertexFormat.Uint32,
		"uint32x2" => WGPUVertexFormat.Uint32x2,
		"uint32x3" => WGPUVertexFormat.Uint32x3,
		"uint32x4" => WGPUVertexFormat.Uint32x4,
		"sint32" => WGPUVertexFormat.Sint32,
		"sint32x2" => WGPUVertexFormat.Sint32x2,
		"sint32x3" => WGPUVertexFormat.Sint32x3,
		"sint32x4" => WGPUVertexFormat.Sint32x4,
	};
}

export function primitiveTopology(topology: GPUPrimitiveTopology): WGPUPrimitiveTopology {
	return match (topology) {
		"point-list" => WGPUPrimitiveTopology.PointList,
		"line-list" => WGPUPrimitiveTopology.LineList,
		"line-strip" => WGPUPrimitiveTopology.LineStrip,
		"triangle-list" => WGPUPrimitiveTopology.TriangleList,
		"triangle-strip" => WGPUPrimitiveTopology.TriangleStrip,
	};
}

export function stencilOperation(operation: GPUStencilOperation): WGPUStencilOperation {
	return match (operation) {
		"keep" => WGPUStencilOperation.Keep,
		"zero" => WGPUStencilOperation.Zero,
		"replace" => WGPUStencilOperation.Replace,
		"invert" => WGPUStencilOperation.Invert,
		"increment-clamp" => WGPUStencilOperation.IncrementClamp,
		"decrement-clamp" => WGPUStencilOperation.DecrementClamp,
		"increment-wrap" => WGPUStencilOperation.IncrementWrap,
		"decrement-wrap" => WGPUStencilOperation.DecrementWrap,
	};
}

export function mipmapFilterMode(filter: GPUMipmapFilterMode): WGPUMipmapFilterMode {
	return match (filter) {
		"nearest" => WGPUMipmapFilterMode.Nearest,
		"linear" => WGPUMipmapFilterMode.Linear,
	};
}

export function stepMode(mode: GPUVertexStepMode): WGPUVertexStepMode {
	return match (mode) {
		"vertex" => WGPUVertexStepMode.Vertex,
		"instance" => WGPUVertexStepMode.Instance,
	};
}

export function addressMode(mode: GPUAddressMode): WGPUAddressMode {
	return match (mode) {
		"clamp-to-edge" => WGPUAddressMode.ClampToEdge,
		"repeat" => WGPUAddressMode.Repeat,
		"mirror-repeat" => WGPUAddressMode.MirrorRepeat,
	};
}

export function filterMode(filter: GPUFilterMode): WGPUFilterMode {
	return match (filter) {
		"nearest" => WGPUFilterMode.Nearest,
		"linear" => WGPUFilterMode.Linear,
	};
}

export function indexFormat(format: GPUIndexFormat): WGPUIndexFormat {
	return match (format) {
		"uint16" => WGPUIndexFormat.Uint16,
		"uint32" => WGPUIndexFormat.Uint32,
	};
}

export function loadOp(op: string | null, index: int32, field: string): WGPULoadOp {
	const name = op ?? "";
	return match (name) {
		"clear" => WGPULoadOp.Clear,
		"load" => WGPULoadOp.Load,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

export function storeOp(op: string | null, index: int32, field: string): WGPUStoreOp {
	const name = op ?? "";
	return match (name) {
		"store" => WGPUStoreOp.Store,
		"discard" => WGPUStoreOp.Discard,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

export function sampleType(sample: GPUTextureSampleType): WGPUTextureSampleType {
	return match (sample) {
		"float" => WGPUTextureSampleType.Float,
		"unfilterable-float" => WGPUTextureSampleType.UnfilterableFloat,
		"depth" => WGPUTextureSampleType.Depth,
		"sint" => WGPUTextureSampleType.Sint,
		"uint" => WGPUTextureSampleType.Uint,
	};
}

export function samplerType(sampler: GPUSamplerBindingType): WGPUSamplerBindingType {
	return match (sampler) {
		"filtering" => WGPUSamplerBindingType.Filtering,
		"non-filtering" => WGPUSamplerBindingType.NonFiltering,
		"comparison" => WGPUSamplerBindingType.Comparison,
	};
}

export function storageBufferType(type: string): WGPUBufferBindingType {
	return match (type) {
		"storage" => WGPUBufferBindingType.Storage,
		"read-only-storage" => WGPUBufferBindingType.ReadOnlyStorage,
		_ => stopOnMember("GPUShaderBinding.bufferType", type),
	};
}

export function storageAccess(access: string): WGPUStorageTextureAccess {
	return match (access) {
		"write-only" => WGPUStorageTextureAccess.WriteOnly,
		"read-only" => WGPUStorageTextureAccess.ReadOnly,
		"read-write" => WGPUStorageTextureAccess.ReadWrite,
		_ => stopOnMember("GPUShaderBinding.storageAccess", access),
	};
}

export function viewDimensionOf(name: GPUTextureViewDimension): WGPUTextureViewDimension {
	return match (name) {
		"2d" => WGPUTextureViewDimension.TwoD,
		"2d-array" => WGPUTextureViewDimension.TwoDArray,
		"cube" => WGPUTextureViewDimension.Cube,
		"cube-array" => WGPUTextureViewDimension.CubeArray,
		"3d" => WGPUTextureViewDimension.ThreeD,
	};
}
