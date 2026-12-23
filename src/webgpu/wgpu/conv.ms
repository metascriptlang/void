import {
	FORMAT_COUNT,
	GPUIndexFormat,
	GPUTextureFormat,
	addressModeNative,
	blendFactorNative,
	blendOperationNative,
	compareNative,
	nativeAt,
	stencilOperationNative,
	textureFormatFacts,
	topologyNative,
	vertexFormatNative,
} from "../types.ms";
import {
	WGPUAddressMode,
	WGPUBlendFactor,
	WGPUBlendOperation,
	WGPUBufferBindingType,
	WGPUCompareFunction,
	WGPUCullMode,
	WGPUFeatureName,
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
import { wgHasFeature } from "./wgpu.h";

export struct FormatInfo {
	native: WGPUTextureFormat;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

export function hasFeature(feature: WGPUFeatureName): boolean { return wgHasFeature(feature as int32) != 0; }

const NATIVE_FORMATS: WGPUTextureFormat[] = [
	WGPUTextureFormat.R8Unorm,
	WGPUTextureFormat.RG8Unorm,
	WGPUTextureFormat.RGBA8Unorm,
	WGPUTextureFormat.RGBA8UnormSrgb,
	WGPUTextureFormat.BGRA8Unorm,
	WGPUTextureFormat.BGRA8UnormSrgb,
	WGPUTextureFormat.RGBA8Uint,
	WGPUTextureFormat.RGBA8Sint,
	WGPUTextureFormat.R16Float,
	WGPUTextureFormat.RG16Float,
	WGPUTextureFormat.RGBA16Float,
	WGPUTextureFormat.RGBA16Uint,
	WGPUTextureFormat.R32Float,
	WGPUTextureFormat.RG32Float,
	WGPUTextureFormat.RGBA32Float,
	WGPUTextureFormat.RGBA32Uint,
	WGPUTextureFormat.R32Uint,
	WGPUTextureFormat.RGB10A2Unorm,
	WGPUTextureFormat.RG11B10Ufloat,
	WGPUTextureFormat.Depth16Unorm,
	WGPUTextureFormat.Depth32Float,
	WGPUTextureFormat.Depth24PlusStencil8,
	WGPUTextureFormat.BC1RGBAUnorm,
	WGPUTextureFormat.BC3RGBAUnorm,
	WGPUTextureFormat.BC4RUnorm,
	WGPUTextureFormat.BC5RGUnorm,
	WGPUTextureFormat.BC7RGBAUnorm,
	WGPUTextureFormat.ETC2RGB8Unorm,
	WGPUTextureFormat.ETC2RGBA8Unorm,
	WGPUTextureFormat.EACR11Unorm,
	WGPUTextureFormat.EACRG11Unorm,
	WGPUTextureFormat.ASTC4x4Unorm,
];

export function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
	const facts = textureFormatFacts(format, member, "wgpu");
	return {
		native: nativeAt(NATIVE_FORMATS, FORMAT_COUNT, facts.index, "wgpu", "native format"),
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
	};
}

const COMPARE_FUNCTIONS: WGPUCompareFunction[] = [
	WGPUCompareFunction.Never,
	WGPUCompareFunction.Less,
	WGPUCompareFunction.Equal,
	WGPUCompareFunction.LessEqual,
	WGPUCompareFunction.Greater,
	WGPUCompareFunction.NotEqual,
	WGPUCompareFunction.GreaterEqual,
	WGPUCompareFunction.Always,
];

export function compareFunction(compare: string | null, member: string): WGPUCompareFunction {
	return compareNative(COMPARE_FUNCTIONS, compare, member, "wgpu");
}

export function cullMode(cull: string): WGPUCullMode {
	return match (cull) {
		"none" => WGPUCullMode.None,
		"front" => WGPUCullMode.Front,
		"back" => WGPUCullMode.Back,
		_ => stopOnMember("primitive.cullMode", cull),
	};
}

export function frontFace(face: string): WGPUFrontFace {
	return match (face) {
		"ccw" => WGPUFrontFace.CCW,
		"cw" => WGPUFrontFace.CW,
		_ => stopOnMember("primitive.frontFace", face),
	};
}

const BLEND_FACTORS: WGPUBlendFactor[] = [
	WGPUBlendFactor.Zero,
	WGPUBlendFactor.One,
	WGPUBlendFactor.Src,
	WGPUBlendFactor.OneMinusSrc,
	WGPUBlendFactor.SrcAlpha,
	WGPUBlendFactor.OneMinusSrcAlpha,
	WGPUBlendFactor.Dst,
	WGPUBlendFactor.OneMinusDst,
	WGPUBlendFactor.DstAlpha,
	WGPUBlendFactor.OneMinusDstAlpha,
	WGPUBlendFactor.SrcAlphaSaturated,
	WGPUBlendFactor.Constant,
	WGPUBlendFactor.OneMinusConstant,
];

export function blendFactor(factor: string | null, member: string): WGPUBlendFactor {
	return blendFactorNative(BLEND_FACTORS, factor, member, "wgpu");
}

export function destinationFactor(factor: string | null, member: string): WGPUBlendFactor {
	if (factor == null) { return WGPUBlendFactor.Zero; }
	return blendFactor(factor, member);
}

const BLEND_OPERATIONS: WGPUBlendOperation[] = [
	WGPUBlendOperation.Add,
	WGPUBlendOperation.Subtract,
	WGPUBlendOperation.ReverseSubtract,
	WGPUBlendOperation.Min,
	WGPUBlendOperation.Max,
];

export function blendOperation(operation: string, member: string): WGPUBlendOperation {
	return blendOperationNative(BLEND_OPERATIONS, operation, member, "wgpu");
}

const VERTEX_FORMATS: WGPUVertexFormat[] = [
	WGPUVertexFormat.Uint8x2,
	WGPUVertexFormat.Uint8x4,
	WGPUVertexFormat.Sint8x2,
	WGPUVertexFormat.Sint8x4,
	WGPUVertexFormat.Unorm8x2,
	WGPUVertexFormat.Unorm8x4,
	WGPUVertexFormat.Snorm8x2,
	WGPUVertexFormat.Snorm8x4,
	WGPUVertexFormat.Uint16x2,
	WGPUVertexFormat.Uint16x4,
	WGPUVertexFormat.Sint16x2,
	WGPUVertexFormat.Sint16x4,
	WGPUVertexFormat.Unorm16x2,
	WGPUVertexFormat.Unorm16x4,
	WGPUVertexFormat.Snorm16x2,
	WGPUVertexFormat.Snorm16x4,
	WGPUVertexFormat.Float16x2,
	WGPUVertexFormat.Float16x4,
	WGPUVertexFormat.Float32,
	WGPUVertexFormat.Float32x2,
	WGPUVertexFormat.Float32x3,
	WGPUVertexFormat.Float32x4,
	WGPUVertexFormat.Uint32,
	WGPUVertexFormat.Uint32x2,
	WGPUVertexFormat.Uint32x3,
	WGPUVertexFormat.Uint32x4,
	WGPUVertexFormat.Sint32,
	WGPUVertexFormat.Sint32x2,
	WGPUVertexFormat.Sint32x3,
	WGPUVertexFormat.Sint32x4,
];

export function vertexFormat(format: string): WGPUVertexFormat {
	return vertexFormatNative(VERTEX_FORMATS, format, "vertex attribute format", "wgpu");
}

const PRIMITIVE_TOPOLOGIES: WGPUPrimitiveTopology[] = [
	WGPUPrimitiveTopology.PointList,
	WGPUPrimitiveTopology.LineList,
	WGPUPrimitiveTopology.LineStrip,
	WGPUPrimitiveTopology.TriangleList,
	WGPUPrimitiveTopology.TriangleStrip,
];

export function primitiveTopology(topology: string | null): WGPUPrimitiveTopology {
	return topologyNative(PRIMITIVE_TOPOLOGIES, topology, "primitive.topology", "wgpu");
}

const STENCIL_OPERATIONS: WGPUStencilOperation[] = [
	WGPUStencilOperation.Keep,
	WGPUStencilOperation.Zero,
	WGPUStencilOperation.Replace,
	WGPUStencilOperation.Invert,
	WGPUStencilOperation.IncrementClamp,
	WGPUStencilOperation.DecrementClamp,
	WGPUStencilOperation.IncrementWrap,
	WGPUStencilOperation.DecrementWrap,
];

export function stencilOperation(operation: string, member: string): WGPUStencilOperation {
	return stencilOperationNative(STENCIL_OPERATIONS, operation, member, "wgpu");
}

export function mipmapFilterMode(filter: string): WGPUMipmapFilterMode {
	return match (filter) {
		"" | "nearest" => WGPUMipmapFilterMode.Nearest,
		"linear" => WGPUMipmapFilterMode.Linear,
		_ => stopOnMember("GPUSamplerDescriptor.mipmapFilter", filter),
	};
}

export function stepMode(mode: string): WGPUVertexStepMode {
	return match (mode) {
		"vertex" => WGPUVertexStepMode.Vertex,
		"instance" => WGPUVertexStepMode.Instance,
		_ => stopOnMember("vertex.buffers stepMode", mode),
	};
}

const ADDRESS_MODES: WGPUAddressMode[] = [
	WGPUAddressMode.ClampToEdge,
	WGPUAddressMode.Repeat,
	WGPUAddressMode.MirrorRepeat,
];

export function addressMode(mode: string, member: string): WGPUAddressMode {
	return addressModeNative(ADDRESS_MODES, mode, member, "wgpu");
}

export function filterMode(filter: string, member: string): WGPUFilterMode {
	return match (filter) {
		"" | "nearest" => WGPUFilterMode.Nearest,
		"linear" => WGPUFilterMode.Linear,
		_ => stopOnMember(member, filter),
	};
}

export function indexFormat(format: GPUIndexFormat): WGPUIndexFormat {
	const value: string = format;
	return match (value) {
		"uint16" => WGPUIndexFormat.Uint16,
		"uint32" => WGPUIndexFormat.Uint32,
		_ => stopOnMember("setIndexBuffer indexFormat", value),
	};
}

function attachmentMember(index: int32, field: string): string {
	return index < 0 ? `depthStencilAttachment.${field}` : `colorAttachments[${index}].${field}`;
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

export function sampleType(sample: string): WGPUTextureSampleType {
	return match (sample) {
		"" | "float" => WGPUTextureSampleType.Float,
		"unfilterable-float" => WGPUTextureSampleType.UnfilterableFloat,
		"sint" => WGPUTextureSampleType.Sint,
		"uint" => WGPUTextureSampleType.Uint,
		_ => stopOnMember("GPUShaderBinding.sampleType", sample),
	};
}

export function bindingViewDimension(dimension: string): WGPUTextureViewDimension {
	return match (dimension) {
		"" | "2d" => WGPUTextureViewDimension.TwoD,
		"2d-array" => WGPUTextureViewDimension.TwoDArray,
		"cube" => WGPUTextureViewDimension.Cube,
		"cube-array" => WGPUTextureViewDimension.CubeArray,
		"3d" => WGPUTextureViewDimension.ThreeD,
		_ => stopOnMember("GPUShaderBinding.viewDimension", dimension),
	};
}

export function samplerType(sampler: string): WGPUSamplerBindingType {
	return match (sampler) {
		"filtering" => WGPUSamplerBindingType.Filtering,
		"non-filtering" => WGPUSamplerBindingType.NonFiltering,
		_ => stopOnMember("GPUShaderBinding.samplerType", sampler),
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

export function viewDimensionOf(name: string): WGPUTextureViewDimension {
	return match (name) {
		"2d" => WGPUTextureViewDimension.TwoD,
		"2d-array" => WGPUTextureViewDimension.TwoDArray,
		"cube" => WGPUTextureViewDimension.Cube,
		"cube-array" => WGPUTextureViewDimension.CubeArray,
		"3d" => WGPUTextureViewDimension.ThreeD,
		_ => stopOnMember("GPUTextureViewDescriptor.dimension", name),
	};
}
