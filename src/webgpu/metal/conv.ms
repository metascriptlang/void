import {
	FORMAT_COUNT,
	GPUColorWrite,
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

const PIXEL_FORMATS: MTLPixelFormat[] = [
	MTLPixelFormat.R8Unorm,
	MTLPixelFormat.RG8Unorm,
	MTLPixelFormat.RGBA8Unorm,
	MTLPixelFormat.RGBA8UnormSrgb,
	MTLPixelFormat.BGRA8Unorm,
	MTLPixelFormat.BGRA8UnormSrgb,
	MTLPixelFormat.RGBA8Uint,
	MTLPixelFormat.RGBA8Sint,
	MTLPixelFormat.R16Float,
	MTLPixelFormat.RG16Float,
	MTLPixelFormat.RGBA16Float,
	MTLPixelFormat.RGBA16Uint,
	MTLPixelFormat.R32Float,
	MTLPixelFormat.RG32Float,
	MTLPixelFormat.RGBA32Float,
	MTLPixelFormat.RGBA32Uint,
	MTLPixelFormat.R32Uint,
	MTLPixelFormat.RGB10A2Unorm,
	MTLPixelFormat.RG11B10Float,
	MTLPixelFormat.Depth16Unorm,
	MTLPixelFormat.Depth32Float,
	MTLPixelFormat.Depth32FloatStencil8,
	MTLPixelFormat.BC1RGBA,
	MTLPixelFormat.BC3RGBA,
	MTLPixelFormat.BC4RUnorm,
	MTLPixelFormat.BC5RGUnorm,
	MTLPixelFormat.BC7RGBAUnorm,
	MTLPixelFormat.ETC2RGB8,
	MTLPixelFormat.EACRGBA8,
	MTLPixelFormat.EACR11Unorm,
	MTLPixelFormat.EACRG11Unorm,
	MTLPixelFormat.ASTC4x4LDR,
];

export function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
	const facts = textureFormatFacts(format, member, "metal");
	return {
		pixel: nativeAt(PIXEL_FORMATS, FORMAT_COUNT, facts.index, "metal", "pixel format"),
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
	};
}

const COMPARE_FUNCTIONS: MTLCompareFunction[] = [
	MTLCompareFunction.Never,
	MTLCompareFunction.Less,
	MTLCompareFunction.Equal,
	MTLCompareFunction.LessEqual,
	MTLCompareFunction.Greater,
	MTLCompareFunction.NotEqual,
	MTLCompareFunction.GreaterEqual,
	MTLCompareFunction.Always,
];

export function compareFunction(compare: string | null, member: string): MTLCompareFunction {
	return compareNative(COMPARE_FUNCTIONS, compare, member, "metal");
}

export function cullMode(cull: string): MTLCullMode {
	return match (cull) {
		"none" => MTLCullMode.None,
		"front" => MTLCullMode.Front,
		"back" => MTLCullMode.Back,
		_ => stopOnMember("primitive.cullMode", cull),
	};
}

export function winding(face: string): MTLWinding {
	return match (face) {
		"ccw" => MTLWinding.CounterClockwise,
		"cw" => MTLWinding.Clockwise,
		_ => stopOnMember("primitive.frontFace", face),
	};
}

const BLEND_FACTORS: MTLBlendFactor[] = [
	MTLBlendFactor.Zero,
	MTLBlendFactor.One,
	MTLBlendFactor.SourceColor,
	MTLBlendFactor.OneMinusSourceColor,
	MTLBlendFactor.SourceAlpha,
	MTLBlendFactor.OneMinusSourceAlpha,
	MTLBlendFactor.DestinationColor,
	MTLBlendFactor.OneMinusDestinationColor,
	MTLBlendFactor.DestinationAlpha,
	MTLBlendFactor.OneMinusDestinationAlpha,
	MTLBlendFactor.SourceAlphaSaturated,
	MTLBlendFactor.BlendColor,
	MTLBlendFactor.OneMinusBlendColor,
];

export function blendFactor(factor: string | null, member: string): MTLBlendFactor {
	return blendFactorNative(BLEND_FACTORS, factor, member, "metal");
}

export function destinationFactor(factor: string | null, member: string): MTLBlendFactor {
	if (factor == null) { return MTLBlendFactor.Zero; }
	return blendFactor(factor, member);
}

const BLEND_OPERATIONS: MTLBlendOperation[] = [
	MTLBlendOperation.Add,
	MTLBlendOperation.Subtract,
	MTLBlendOperation.ReverseSubtract,
	MTLBlendOperation.Min,
	MTLBlendOperation.Max,
];

export function blendOperation(operation: string, member: string): MTLBlendOperation {
	return blendOperationNative(BLEND_OPERATIONS, operation, member, "metal");
}

const STENCIL_OPERATIONS: MTLStencilOperation[] = [
	MTLStencilOperation.Keep,
	MTLStencilOperation.Zero,
	MTLStencilOperation.Replace,
	MTLStencilOperation.Invert,
	MTLStencilOperation.IncrementClamp,
	MTLStencilOperation.DecrementClamp,
	MTLStencilOperation.IncrementWrap,
	MTLStencilOperation.DecrementWrap,
];

export function stencilOperation(operation: string, member: string): MTLStencilOperation {
	return stencilOperationNative(STENCIL_OPERATIONS, operation, member, "metal");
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

const VERTEX_FORMATS: MTLVertexFormat[] = [
	MTLVertexFormat.UChar2,
	MTLVertexFormat.UChar4,
	MTLVertexFormat.Char2,
	MTLVertexFormat.Char4,
	MTLVertexFormat.UChar2Normalized,
	MTLVertexFormat.UChar4Normalized,
	MTLVertexFormat.Char2Normalized,
	MTLVertexFormat.Char4Normalized,
	MTLVertexFormat.UShort2,
	MTLVertexFormat.UShort4,
	MTLVertexFormat.Short2,
	MTLVertexFormat.Short4,
	MTLVertexFormat.UShort2Normalized,
	MTLVertexFormat.UShort4Normalized,
	MTLVertexFormat.Short2Normalized,
	MTLVertexFormat.Short4Normalized,
	MTLVertexFormat.Half2,
	MTLVertexFormat.Half4,
	MTLVertexFormat.Float,
	MTLVertexFormat.Float2,
	MTLVertexFormat.Float3,
	MTLVertexFormat.Float4,
	MTLVertexFormat.UInt,
	MTLVertexFormat.UInt2,
	MTLVertexFormat.UInt3,
	MTLVertexFormat.UInt4,
	MTLVertexFormat.Int,
	MTLVertexFormat.Int2,
	MTLVertexFormat.Int3,
	MTLVertexFormat.Int4,
];

export function vertexFormat(format: string): MTLVertexFormat {
	return vertexFormatNative(VERTEX_FORMATS, format, "vertex attribute format", "metal");
}

const ADDRESS_MODES: MTLSamplerAddressMode[] = [
	MTLSamplerAddressMode.ClampToEdge,
	MTLSamplerAddressMode.Repeat,
	MTLSamplerAddressMode.MirrorRepeat,
];

export function addressMode(mode: string, member: string): MTLSamplerAddressMode {
	return addressModeNative(ADDRESS_MODES, mode, member, "metal");
}

export function filterMode(filter: string, member: string): MTLSamplerMinMagFilter {
	return match (filter) {
		"" | "nearest" => MTLSamplerMinMagFilter.Nearest,
		"linear" => MTLSamplerMinMagFilter.Linear,
		_ => stopOnMember(member, filter),
	};
}

export function mipFilterMode(filter: string, member: string): MTLSamplerMipFilter {
	return match (filter) {
		"" | "nearest" => MTLSamplerMipFilter.Nearest,
		"linear" => MTLSamplerMipFilter.Linear,
		_ => stopOnMember(member, filter),
	};
}

const PRIMITIVE_TYPES: MTLPrimitiveType[] = [
	MTLPrimitiveType.Point,
	MTLPrimitiveType.Line,
	MTLPrimitiveType.LineStrip,
	MTLPrimitiveType.Triangle,
	MTLPrimitiveType.TriangleStrip,
];

export function primitiveType(topology: string | null): MTLPrimitiveType {
	return topologyNative(PRIMITIVE_TYPES, topology, "primitive.topology", "metal");
}

@inline export function indexType(format: GPUIndexFormat): MTLIndexType {
	const value: string = format;
	return match (value) {
		"uint16" => MTLIndexType.UInt16,
		"uint32" => MTLIndexType.UInt32,
		_ => stopOnMember("setIndexBuffer indexFormat", value),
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
