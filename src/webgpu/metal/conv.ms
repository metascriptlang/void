import {
	GPUAddressMode,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUColorWrite,
	GPUCompareFunction,
	GPUCullMode,
	GPUFilterMode,
	GPUFrontFace,
	GPUIndexFormat,
	GPUMipmapFilterMode,
	GPUPrimitiveTopology,
	GPUStencilOperation,
	GPUTextureFormat,
	GPUVertexFormat,
	textureFormatFacts,
} from "../types.ms";
import { colorWriteBits } from "../validate.ms";
import {
	MTLBlendFactor,
	MTLBlendOperation,
	MTLColorWriteMask,
	MTLCompareFunction,
	MTLCullMode,
	MTLIndexType,
	MTLLoadAction,
	MTLPixelFormat,
	MTLPrimitiveType,
	MTLSamplerAddressMode,
	MTLSamplerMinMagFilter,
	MTLSamplerMipFilter,
	MTLStencilOperation,
	MTLStoreAction,
	MTLVertexFormat,
	MTLWinding,
} from "./constants";
import { stopOnMember } from "./stop";

@inline export function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }

export struct FormatInfo {
	pixel: MTLPixelFormat;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

function pixelFormat(format: GPUTextureFormat): MTLPixelFormat {
	return match (format) {
		"r8unorm" => MTLPixelFormat.R8Unorm,
		"rg8unorm" => MTLPixelFormat.RG8Unorm,
		"rgba8unorm" => MTLPixelFormat.RGBA8Unorm,
		"rgba8unorm-srgb" => MTLPixelFormat.RGBA8UnormSrgb,
		"bgra8unorm" => MTLPixelFormat.BGRA8Unorm,
		"bgra8unorm-srgb" => MTLPixelFormat.BGRA8UnormSrgb,
		"rgba8uint" => MTLPixelFormat.RGBA8Uint,
		"rgba8sint" => MTLPixelFormat.RGBA8Sint,
		"r16float" => MTLPixelFormat.R16Float,
		"rg16float" => MTLPixelFormat.RG16Float,
		"rgba16float" => MTLPixelFormat.RGBA16Float,
		"rgba16uint" => MTLPixelFormat.RGBA16Uint,
		"r32float" => MTLPixelFormat.R32Float,
		"rg32float" => MTLPixelFormat.RG32Float,
		"rgba32float" => MTLPixelFormat.RGBA32Float,
		"rgba32uint" => MTLPixelFormat.RGBA32Uint,
		"r32uint" => MTLPixelFormat.R32Uint,
		"rgb10a2unorm" => MTLPixelFormat.RGB10A2Unorm,
		"rg11b10ufloat" => MTLPixelFormat.RG11B10Float,
		"depth16unorm" => MTLPixelFormat.Depth16Unorm,
		"depth32float" => MTLPixelFormat.Depth32Float,
		"depth24plus-stencil8" => MTLPixelFormat.Depth32FloatStencil8,
		"bc1-rgba-unorm" => MTLPixelFormat.BC1RGBA,
		"bc3-rgba-unorm" => MTLPixelFormat.BC3RGBA,
		"bc4-r-unorm" => MTLPixelFormat.BC4RUnorm,
		"bc5-rg-unorm" => MTLPixelFormat.BC5RGUnorm,
		"bc7-rgba-unorm" => MTLPixelFormat.BC7RGBAUnorm,
		"etc2-rgb8unorm" => MTLPixelFormat.ETC2RGB8,
		"etc2-rgba8unorm" => MTLPixelFormat.EACRGBA8,
		"eac-r11unorm" => MTLPixelFormat.EACR11Unorm,
		"eac-rg11unorm" => MTLPixelFormat.EACRG11Unorm,
		"astc-4x4-unorm" => MTLPixelFormat.ASTC4x4LDR,
	};
}

export function formatInfo(format: GPUTextureFormat): FormatInfo {
	const facts = textureFormatFacts(format);
	return {
		pixel: pixelFormat(format),
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
	};
}

export function compareFunction(compare: GPUCompareFunction): MTLCompareFunction {
	return match (compare) {
		"never" => MTLCompareFunction.Never,
		"less" => MTLCompareFunction.Less,
		"equal" => MTLCompareFunction.Equal,
		"less-equal" => MTLCompareFunction.LessEqual,
		"greater" => MTLCompareFunction.Greater,
		"not-equal" => MTLCompareFunction.NotEqual,
		"greater-equal" => MTLCompareFunction.GreaterEqual,
		"always" => MTLCompareFunction.Always,
	};
}

export function cullMode(cull: GPUCullMode): MTLCullMode {
	return match (cull) {
		"none" => MTLCullMode.None,
		"front" => MTLCullMode.Front,
		"back" => MTLCullMode.Back,
	};
}

export function winding(face: GPUFrontFace): MTLWinding {
	return match (face) {
		"ccw" => MTLWinding.CounterClockwise,
		"cw" => MTLWinding.Clockwise,
	};
}

export function blendFactor(factor: GPUBlendFactor): MTLBlendFactor {
	return match (factor) {
		"zero" => MTLBlendFactor.Zero,
		"one" => MTLBlendFactor.One,
		"src" => MTLBlendFactor.SourceColor,
		"one-minus-src" => MTLBlendFactor.OneMinusSourceColor,
		"src-alpha" => MTLBlendFactor.SourceAlpha,
		"one-minus-src-alpha" => MTLBlendFactor.OneMinusSourceAlpha,
		"dst" => MTLBlendFactor.DestinationColor,
		"one-minus-dst" => MTLBlendFactor.OneMinusDestinationColor,
		"dst-alpha" => MTLBlendFactor.DestinationAlpha,
		"one-minus-dst-alpha" => MTLBlendFactor.OneMinusDestinationAlpha,
		"src-alpha-saturated" => MTLBlendFactor.SourceAlphaSaturated,
		"constant" => MTLBlendFactor.BlendColor,
		"one-minus-constant" => MTLBlendFactor.OneMinusBlendColor,
	};
}

export function blendOperation(operation: GPUBlendOperation): MTLBlendOperation {
	return match (operation) {
		"add" => MTLBlendOperation.Add,
		"subtract" => MTLBlendOperation.Subtract,
		"reverse-subtract" => MTLBlendOperation.ReverseSubtract,
		"min" => MTLBlendOperation.Min,
		"max" => MTLBlendOperation.Max,
	};
}

export function stencilOperation(operation: GPUStencilOperation): MTLStencilOperation {
	return match (operation) {
		"keep" => MTLStencilOperation.Keep,
		"zero" => MTLStencilOperation.Zero,
		"replace" => MTLStencilOperation.Replace,
		"invert" => MTLStencilOperation.Invert,
		"increment-clamp" => MTLStencilOperation.IncrementClamp,
		"decrement-clamp" => MTLStencilOperation.DecrementClamp,
		"increment-wrap" => MTLStencilOperation.IncrementWrap,
		"decrement-wrap" => MTLStencilOperation.DecrementWrap,
	};
}

export function colorWriteMask(mask: int32 | null): int32 {
	const bits = colorWriteBits(mask);
	let native = 0;
	if (has(bits, GPUColorWrite.RED as int32)) { native |= MTLColorWriteMask.Red as int32; }
	if (has(bits, GPUColorWrite.GREEN as int32)) { native |= MTLColorWriteMask.Green as int32; }
	if (has(bits, GPUColorWrite.BLUE as int32)) { native |= MTLColorWriteMask.Blue as int32; }
	if (has(bits, GPUColorWrite.ALPHA as int32)) { native |= MTLColorWriteMask.Alpha as int32; }
	return native;
}

export function vertexFormat(format: GPUVertexFormat): MTLVertexFormat {
	return match (format) {
		"uint8x2" => MTLVertexFormat.UChar2,
		"uint8x4" => MTLVertexFormat.UChar4,
		"sint8x2" => MTLVertexFormat.Char2,
		"sint8x4" => MTLVertexFormat.Char4,
		"unorm8x2" => MTLVertexFormat.UChar2Normalized,
		"unorm8x4" => MTLVertexFormat.UChar4Normalized,
		"snorm8x2" => MTLVertexFormat.Char2Normalized,
		"snorm8x4" => MTLVertexFormat.Char4Normalized,
		"uint16x2" => MTLVertexFormat.UShort2,
		"uint16x4" => MTLVertexFormat.UShort4,
		"sint16x2" => MTLVertexFormat.Short2,
		"sint16x4" => MTLVertexFormat.Short4,
		"unorm16x2" => MTLVertexFormat.UShort2Normalized,
		"unorm16x4" => MTLVertexFormat.UShort4Normalized,
		"snorm16x2" => MTLVertexFormat.Short2Normalized,
		"snorm16x4" => MTLVertexFormat.Short4Normalized,
		"float16x2" => MTLVertexFormat.Half2,
		"float16x4" => MTLVertexFormat.Half4,
		"float32" => MTLVertexFormat.Float,
		"float32x2" => MTLVertexFormat.Float2,
		"float32x3" => MTLVertexFormat.Float3,
		"float32x4" => MTLVertexFormat.Float4,
		"uint32" => MTLVertexFormat.UInt,
		"uint32x2" => MTLVertexFormat.UInt2,
		"uint32x3" => MTLVertexFormat.UInt3,
		"uint32x4" => MTLVertexFormat.UInt4,
		"sint32" => MTLVertexFormat.Int,
		"sint32x2" => MTLVertexFormat.Int2,
		"sint32x3" => MTLVertexFormat.Int3,
		"sint32x4" => MTLVertexFormat.Int4,
	};
}

export function addressMode(mode: GPUAddressMode): MTLSamplerAddressMode {
	return match (mode) {
		"clamp-to-edge" => MTLSamplerAddressMode.ClampToEdge,
		"repeat" => MTLSamplerAddressMode.Repeat,
		"mirror-repeat" => MTLSamplerAddressMode.MirrorRepeat,
	};
}

export function filterMode(filter: GPUFilterMode): MTLSamplerMinMagFilter {
	return match (filter) {
		"nearest" => MTLSamplerMinMagFilter.Nearest,
		"linear" => MTLSamplerMinMagFilter.Linear,
	};
}

export function mipFilterMode(filter: GPUMipmapFilterMode): MTLSamplerMipFilter {
	return match (filter) {
		"nearest" => MTLSamplerMipFilter.Nearest,
		"linear" => MTLSamplerMipFilter.Linear,
	};
}

export function primitiveType(topology: GPUPrimitiveTopology): MTLPrimitiveType {
	return match (topology) {
		"point-list" => MTLPrimitiveType.Point,
		"line-list" => MTLPrimitiveType.Line,
		"line-strip" => MTLPrimitiveType.LineStrip,
		"triangle-list" => MTLPrimitiveType.Triangle,
		"triangle-strip" => MTLPrimitiveType.TriangleStrip,
	};
}

@inline export function indexType(format: GPUIndexFormat): MTLIndexType {
	return match (format) {
		"uint16" => MTLIndexType.UInt16,
		"uint32" => MTLIndexType.UInt32,
	};
}

function attachmentMember(slot: int32, member: string): string {
	return slot < 0 ? member : `colorAttachments[${slot}].${member}`;
}

@inline export function loadAction(
	loadOp: string | null,
	slot: int32,
	member: string,
): MTLLoadAction {
	const name = loadOp ?? "";
	return match (name) {
		"clear" => MTLLoadAction.Clear,
		"load" => MTLLoadAction.Load,
		_ => stopOnMember(attachmentMember(slot, member), name),
	};
}

@inline export function storeAction(
	storeOp: string | null,
	resolve: boolean,
	slot: int32,
	member: string,
): MTLStoreAction {
	const name = storeOp ?? "";
	return match (name) {
		"store" => resolve ? MTLStoreAction.StoreAndMultisampleResolve : MTLStoreAction.Store,
		"discard" => resolve ? MTLStoreAction.MultisampleResolve : MTLStoreAction.DontCare,
		_ => stopOnMember(attachmentMember(slot, member), name),
	};
}
