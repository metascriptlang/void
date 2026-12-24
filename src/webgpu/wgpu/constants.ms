import {
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
} from "../types.ms";
import { stop } from "./stop";
import { wgConstantsDisagreement } from "./wgpu.h";

// Values of the WGPU enums in webgpu.h, the emdawnwebgpu port header.
export enum WGPUTextureFormat {
	R8Unorm = 0x01,
	R16Float = 0x09,
	RG8Unorm = 0x0A,
	R32Float = 0x0E,
	R32Uint = 0x0F,
	RG16Float = 0x15,
	RGBA8Unorm = 0x16,
	RGBA8UnormSrgb = 0x17,
	RGBA8Uint = 0x19,
	RGBA8Sint = 0x1A,
	BGRA8Unorm = 0x1B,
	BGRA8UnormSrgb = 0x1C,
	RGB10A2Unorm = 0x1E,
	RG11B10Ufloat = 0x1F,
	RG32Float = 0x21,
	RGBA16Uint = 0x26,
	RGBA16Float = 0x28,
	RGBA32Float = 0x29,
	RGBA32Uint = 0x2A,
	Depth16Unorm = 0x2D,
	Depth24PlusStencil8 = 0x2F,
	Depth32Float = 0x30,
	BC1RGBAUnorm = 0x32,
	BC3RGBAUnorm = 0x36,
	BC4RUnorm = 0x38,
	BC5RGUnorm = 0x3A,
	BC7RGBAUnorm = 0x3E,
	ETC2RGB8Unorm = 0x40,
	ETC2RGBA8Unorm = 0x44,
	EACR11Unorm = 0x46,
	EACRG11Unorm = 0x48,
	ASTC4x4Unorm = 0x4A,
}

export enum WGPUFeatureName {
	DepthClipControl = 0x02,
	Depth32FloatStencil8 = 0x03,
	TextureCompressionBC = 0x04,
	TextureCompressionETC2 = 0x06,
	TextureCompressionASTC = 0x07,
	TimestampQuery = 0x09,
	IndirectFirstInstance = 0x0A,
	ShaderF16 = 0x0B,
	RG11B10UfloatRenderable = 0x0C,
	BGRA8UnormStorage = 0x0D,
	Float32Filterable = 0x0E,
	Float32Blendable = 0x0F,
	DualSourceBlending = 0x11,
}

export enum WGPUPrimitiveTopology {
	PointList = 1,
	LineList = 2,
	LineStrip = 3,
	TriangleList = 4,
	TriangleStrip = 5,
}

export enum WGPUTextureDimension {
	TwoD = 2,
	ThreeD = 3,
}

export enum WGPUTextureViewDimension {
	TwoD = 2,
	TwoDArray = 3,
	Cube = 4,
	CubeArray = 5,
	ThreeD = 6,
}

export enum WGPUMipmapFilterMode {
	Nearest = 1,
	Linear = 2,
}

export enum WGPUBufferBindingType {
	Storage = 3,
	ReadOnlyStorage = 4,
}

export enum WGPUStorageTextureAccess {
	WriteOnly = 2,
	ReadOnly = 3,
	ReadWrite = 4,
}

export enum WGPUTextureSampleType {
	Float = 2,
	UnfilterableFloat = 3,
	Depth = 4,
	Sint = 5,
	Uint = 6,
}

export enum WGPUSamplerBindingType {
	Filtering = 2,
	NonFiltering = 3,
	Comparison = 4,
}

export enum WGPUTextureAspect {
	All = 1,
	DepthOnly = 3,
}

export enum WGPULoadOp {
	Load = 1,
	Clear = 2,
}

export enum WGPUStoreOp {
	Store = 1,
	Discard = 2,
}

export enum WGPUVertexStepMode {
	Vertex = 1,
	Instance = 2,
}

export enum WGPUCullMode {
	None = 1,
	Front = 2,
	Back = 3,
}

export enum WGPUFrontFace {
	CCW = 1,
	CW = 2,
}

export enum WGPUCompareFunction {
	Never = 1,
	Less = 2,
	Equal = 3,
	LessEqual = 4,
	Greater = 5,
	NotEqual = 6,
	GreaterEqual = 7,
	Always = 8,
}

export enum WGPUBlendFactor {
	Zero = 1,
	One = 2,
	Src = 3,
	OneMinusSrc = 4,
	SrcAlpha = 5,
	OneMinusSrcAlpha = 6,
	Dst = 7,
	OneMinusDst = 8,
	DstAlpha = 9,
	OneMinusDstAlpha = 10,
	SrcAlphaSaturated = 11,
	Constant = 12,
	OneMinusConstant = 13,
}

export enum WGPUBlendOperation {
	Add = 1,
	Subtract = 2,
	ReverseSubtract = 3,
	Min = 4,
	Max = 5,
}

export enum WGPUStencilOperation {
	Keep = 1,
	Zero = 2,
	Replace = 3,
	Invert = 4,
	IncrementClamp = 5,
	DecrementClamp = 6,
	IncrementWrap = 7,
	DecrementWrap = 8,
}

export enum WGPUVertexFormat {
	Float32 = 0x1C,
	Float32x2 = 0x1D,
	Float32x3 = 0x1E,
	Float32x4 = 0x1F,
	Uint32 = 0x20,
	Uint32x2 = 0x21,
	Uint32x3 = 0x22,
	Uint32x4 = 0x23,
	Sint32 = 0x24,
	Sint32x2 = 0x25,
	Sint32x3 = 0x26,
	Sint32x4 = 0x27,
	Uint8x2 = 0x02,
	Uint8x4 = 0x03,
	Sint8x2 = 0x05,
	Sint8x4 = 0x06,
	Unorm8x2 = 0x08,
	Unorm8x4 = 0x09,
	Snorm8x2 = 0x0B,
	Snorm8x4 = 0x0C,
	Uint16x2 = 0x0E,
	Uint16x4 = 0x0F,
	Sint16x2 = 0x11,
	Sint16x4 = 0x12,
	Unorm16x2 = 0x14,
	Unorm16x4 = 0x15,
	Snorm16x2 = 0x17,
	Snorm16x4 = 0x18,
	Float16x2 = 0x1A,
	Float16x4 = 0x1B,
}

export enum WGPUAddressMode {
	ClampToEdge = 1,
	Repeat = 2,
	MirrorRepeat = 3,
}

export enum WGPUFilterMode {
	Nearest = 1,
	Linear = 2,
}

export enum WGPUIndexFormat {
	Uint16 = 1,
	Uint32 = 2,
}

enum WGPUColorWriteMask {
	All = 0xF,
}

export enum Limit {
	TextureDimension1D,
	TextureDimension2D,
	TextureDimension3D,
	TextureArrayLayers,
	BindGroups,
	SampledTextures,
	Samplers,
	StorageBuffers,
	StorageTextures,
	UniformBuffers,
	UniformBindingSize,
	StorageBindingSize,
	VertexBuffers,
	VertexAttributes,
	ColorAttachments,
	WorkgroupSizeX,
	WorkgroupSizeY,
	WorkgroupSizeZ,
	WorkgroupInvocations,
	WorkgroupsPerDimension,
	UniformAlignment,
	StorageAlignment,
}

export enum LayoutKind {
	Uniform,
	Texture,
	Sampler,
	StorageBuffer,
	StorageTexture,
}

export const LAYOUT_STRIDE = 6;
export const PL_BUFFER_COUNT = 0;
export const PL_TARGET_COUNT = 1;
export const PL_TOPOLOGY = 2;
export const PL_STRIP_INDEX_FORMAT = 3;
export const PL_CULL_MODE = 4;
export const PL_FRONT_FACE = 5;
export const PL_SAMPLE_COUNT = 6;
export const PL_DEPTH_FORMAT = 7;
export const PL_DEPTH_WRITE = 8;
export const PL_DEPTH_COMPARE = 9;
export const PL_STENCIL_READ_MASK = 10;
export const PL_STENCIL_WRITE_MASK = 11;
export const PL_DEPTH_BIAS = 12;
export const PL_STENCIL_FRONT = 13;
export const PL_STENCIL_BACK = 17;
export const PL_UNCLIPPED_DEPTH = 21;
export const PL_BUFFERS = 22;
export const PL_BUFFER_STRIDE = 3 + GPU_MAX_VERTEX_ATTRIBUTES * 3;
export const PL_TARGETS = PL_BUFFERS + GPU_MAX_VERTEX_BUFFERS * PL_BUFFER_STRIDE;
export const PL_TARGET_STRIDE = 10;
export const PL_SIZE = PL_TARGETS + GPU_MAX_COLOR_ATTACHMENTS * PL_TARGET_STRIDE;
export const PASS_COLOR_COUNT = 0;
export const PASS_WIDTH = 1;
export const PASS_HEIGHT = 2;
export const PASS_TIMESTAMP_BEGIN = 3;
export const PASS_TIMESTAMP_END = 4;
export const PASS_DEPTH_LOAD = 5;
export const PASS_DEPTH_STORE = 6;
export const PASS_DEPTH_STENCIL = 7;
export const PASS_STENCIL_LOAD = 8;
export const PASS_STENCIL_STORE = 9;
export const PASS_COLOR_OPS = 10;
export const PASS_COLOR_OP_STRIDE = 3;
export const PASS_SIZE = PASS_COLOR_OPS + GPU_MAX_COLOR_ATTACHMENTS * PASS_COLOR_OP_STRIDE;
export const PASS_DEPTH_CLEAR = GPU_MAX_COLOR_ATTACHMENTS * 4;
export const PASS_STENCIL_CLEAR = PASS_DEPTH_CLEAR + 1;

const MIRRORED_CONSTANTS: int32[] = [
	WGPUTextureFormat.R8Unorm as int32,
	WGPUTextureFormat.R16Float as int32,
	WGPUTextureFormat.RG8Unorm as int32,
	WGPUTextureFormat.R32Float as int32,
	WGPUTextureFormat.R32Uint as int32,
	WGPUTextureFormat.RG16Float as int32,
	WGPUTextureFormat.RGBA8Unorm as int32,
	WGPUTextureFormat.RGBA8UnormSrgb as int32,
	WGPUTextureFormat.RGBA8Uint as int32,
	WGPUTextureFormat.RGBA8Sint as int32,
	WGPUTextureFormat.BGRA8Unorm as int32,
	WGPUTextureFormat.BGRA8UnormSrgb as int32,
	WGPUTextureFormat.RGB10A2Unorm as int32,
	WGPUTextureFormat.RG11B10Ufloat as int32,
	WGPUTextureFormat.RG32Float as int32,
	WGPUTextureFormat.RGBA16Uint as int32,
	WGPUTextureFormat.RGBA16Float as int32,
	WGPUTextureFormat.RGBA32Float as int32,
	WGPUTextureFormat.RGBA32Uint as int32,
	WGPUTextureFormat.Depth16Unorm as int32,
	WGPUTextureFormat.Depth24PlusStencil8 as int32,
	WGPUTextureFormat.Depth32Float as int32,
	WGPUTextureFormat.BC1RGBAUnorm as int32,
	WGPUTextureFormat.BC3RGBAUnorm as int32,
	WGPUTextureFormat.BC4RUnorm as int32,
	WGPUTextureFormat.BC5RGUnorm as int32,
	WGPUTextureFormat.BC7RGBAUnorm as int32,
	WGPUTextureFormat.ETC2RGB8Unorm as int32,
	WGPUTextureFormat.ETC2RGBA8Unorm as int32,
	WGPUTextureFormat.EACR11Unorm as int32,
	WGPUTextureFormat.EACRG11Unorm as int32,
	WGPUTextureFormat.ASTC4x4Unorm as int32,
	WGPUFeatureName.DepthClipControl as int32,
	WGPUFeatureName.Depth32FloatStencil8 as int32,
	WGPUFeatureName.TextureCompressionBC as int32,
	WGPUFeatureName.TextureCompressionETC2 as int32,
	WGPUFeatureName.TextureCompressionASTC as int32,
	WGPUFeatureName.TimestampQuery as int32,
	WGPUFeatureName.IndirectFirstInstance as int32,
	WGPUFeatureName.ShaderF16 as int32,
	WGPUFeatureName.RG11B10UfloatRenderable as int32,
	WGPUFeatureName.BGRA8UnormStorage as int32,
	WGPUFeatureName.Float32Filterable as int32,
	WGPUFeatureName.Float32Blendable as int32,
	WGPUFeatureName.DualSourceBlending as int32,
	WGPUPrimitiveTopology.PointList as int32,
	WGPUPrimitiveTopology.LineList as int32,
	WGPUPrimitiveTopology.LineStrip as int32,
	WGPUPrimitiveTopology.TriangleList as int32,
	WGPUPrimitiveTopology.TriangleStrip as int32,
	WGPUTextureDimension.TwoD as int32,
	WGPUTextureDimension.ThreeD as int32,
	WGPUTextureViewDimension.TwoD as int32,
	WGPUTextureViewDimension.TwoDArray as int32,
	WGPUTextureViewDimension.Cube as int32,
	WGPUTextureViewDimension.CubeArray as int32,
	WGPUTextureViewDimension.ThreeD as int32,
	WGPUMipmapFilterMode.Nearest as int32,
	WGPUMipmapFilterMode.Linear as int32,
	WGPUBufferBindingType.Storage as int32,
	WGPUBufferBindingType.ReadOnlyStorage as int32,
	WGPUStorageTextureAccess.WriteOnly as int32,
	WGPUStorageTextureAccess.ReadOnly as int32,
	WGPUStorageTextureAccess.ReadWrite as int32,
	WGPUTextureSampleType.Float as int32,
	WGPUTextureSampleType.UnfilterableFloat as int32,
	WGPUTextureSampleType.Depth as int32,
	WGPUTextureSampleType.Sint as int32,
	WGPUTextureSampleType.Uint as int32,
	WGPUSamplerBindingType.Filtering as int32,
	WGPUSamplerBindingType.NonFiltering as int32,
	WGPUSamplerBindingType.Comparison as int32,
	WGPUTextureAspect.All as int32,
	WGPUTextureAspect.DepthOnly as int32,
	WGPULoadOp.Load as int32,
	WGPULoadOp.Clear as int32,
	WGPUStoreOp.Store as int32,
	WGPUStoreOp.Discard as int32,
	WGPUVertexStepMode.Vertex as int32,
	WGPUVertexStepMode.Instance as int32,
	WGPUCullMode.None as int32,
	WGPUCullMode.Front as int32,
	WGPUCullMode.Back as int32,
	WGPUFrontFace.CCW as int32,
	WGPUFrontFace.CW as int32,
	WGPUCompareFunction.Never as int32,
	WGPUCompareFunction.Less as int32,
	WGPUCompareFunction.Equal as int32,
	WGPUCompareFunction.LessEqual as int32,
	WGPUCompareFunction.Greater as int32,
	WGPUCompareFunction.NotEqual as int32,
	WGPUCompareFunction.GreaterEqual as int32,
	WGPUCompareFunction.Always as int32,
	WGPUBlendFactor.Zero as int32,
	WGPUBlendFactor.One as int32,
	WGPUBlendFactor.Src as int32,
	WGPUBlendFactor.OneMinusSrc as int32,
	WGPUBlendFactor.SrcAlpha as int32,
	WGPUBlendFactor.OneMinusSrcAlpha as int32,
	WGPUBlendFactor.Dst as int32,
	WGPUBlendFactor.OneMinusDst as int32,
	WGPUBlendFactor.DstAlpha as int32,
	WGPUBlendFactor.OneMinusDstAlpha as int32,
	WGPUBlendFactor.SrcAlphaSaturated as int32,
	WGPUBlendFactor.Constant as int32,
	WGPUBlendFactor.OneMinusConstant as int32,
	WGPUBlendOperation.Add as int32,
	WGPUBlendOperation.Subtract as int32,
	WGPUBlendOperation.ReverseSubtract as int32,
	WGPUBlendOperation.Min as int32,
	WGPUBlendOperation.Max as int32,
	WGPUStencilOperation.Keep as int32,
	WGPUStencilOperation.Zero as int32,
	WGPUStencilOperation.Replace as int32,
	WGPUStencilOperation.Invert as int32,
	WGPUStencilOperation.IncrementClamp as int32,
	WGPUStencilOperation.DecrementClamp as int32,
	WGPUStencilOperation.IncrementWrap as int32,
	WGPUStencilOperation.DecrementWrap as int32,
	WGPUVertexFormat.Float32 as int32,
	WGPUVertexFormat.Float32x2 as int32,
	WGPUVertexFormat.Float32x3 as int32,
	WGPUVertexFormat.Float32x4 as int32,
	WGPUVertexFormat.Uint32 as int32,
	WGPUVertexFormat.Uint32x2 as int32,
	WGPUVertexFormat.Uint32x3 as int32,
	WGPUVertexFormat.Uint32x4 as int32,
	WGPUVertexFormat.Sint32 as int32,
	WGPUVertexFormat.Sint32x2 as int32,
	WGPUVertexFormat.Sint32x3 as int32,
	WGPUVertexFormat.Sint32x4 as int32,
	WGPUVertexFormat.Uint8x2 as int32,
	WGPUVertexFormat.Uint8x4 as int32,
	WGPUVertexFormat.Sint8x2 as int32,
	WGPUVertexFormat.Sint8x4 as int32,
	WGPUVertexFormat.Unorm8x2 as int32,
	WGPUVertexFormat.Unorm8x4 as int32,
	WGPUVertexFormat.Snorm8x2 as int32,
	WGPUVertexFormat.Snorm8x4 as int32,
	WGPUVertexFormat.Uint16x2 as int32,
	WGPUVertexFormat.Uint16x4 as int32,
	WGPUVertexFormat.Sint16x2 as int32,
	WGPUVertexFormat.Sint16x4 as int32,
	WGPUVertexFormat.Unorm16x2 as int32,
	WGPUVertexFormat.Unorm16x4 as int32,
	WGPUVertexFormat.Snorm16x2 as int32,
	WGPUVertexFormat.Snorm16x4 as int32,
	WGPUVertexFormat.Float16x2 as int32,
	WGPUVertexFormat.Float16x4 as int32,
	WGPUAddressMode.ClampToEdge as int32,
	WGPUAddressMode.Repeat as int32,
	WGPUAddressMode.MirrorRepeat as int32,
	WGPUFilterMode.Nearest as int32,
	WGPUFilterMode.Linear as int32,
	WGPUIndexFormat.Uint16 as int32,
	WGPUIndexFormat.Uint32 as int32,
	WGPUColorWriteMask.All as int32,
	Limit.TextureDimension1D as int32,
	Limit.TextureDimension2D as int32,
	Limit.TextureDimension3D as int32,
	Limit.TextureArrayLayers as int32,
	Limit.BindGroups as int32,
	Limit.SampledTextures as int32,
	Limit.Samplers as int32,
	Limit.StorageBuffers as int32,
	Limit.StorageTextures as int32,
	Limit.UniformBuffers as int32,
	Limit.UniformBindingSize as int32,
	Limit.StorageBindingSize as int32,
	Limit.VertexBuffers as int32,
	Limit.VertexAttributes as int32,
	Limit.ColorAttachments as int32,
	Limit.WorkgroupSizeX as int32,
	Limit.WorkgroupSizeY as int32,
	Limit.WorkgroupSizeZ as int32,
	Limit.WorkgroupInvocations as int32,
	Limit.WorkgroupsPerDimension as int32,
	Limit.UniformAlignment as int32,
	Limit.StorageAlignment as int32,
	LayoutKind.Uniform as int32,
	LayoutKind.Texture as int32,
	LayoutKind.Sampler as int32,
	LayoutKind.StorageBuffer as int32,
	LayoutKind.StorageTexture as int32,
	LAYOUT_STRIDE,
	PL_BUFFER_COUNT,
	PL_TARGET_COUNT,
	PL_TOPOLOGY,
	PL_STRIP_INDEX_FORMAT,
	PL_CULL_MODE,
	PL_FRONT_FACE,
	PL_SAMPLE_COUNT,
	PL_DEPTH_FORMAT,
	PL_DEPTH_WRITE,
	PL_DEPTH_COMPARE,
	PL_STENCIL_READ_MASK,
	PL_STENCIL_WRITE_MASK,
	PL_DEPTH_BIAS,
	PL_STENCIL_FRONT,
	PL_STENCIL_BACK,
	PL_UNCLIPPED_DEPTH,
	PL_BUFFERS,
	PL_TARGET_STRIDE,
	PASS_COLOR_COUNT,
	PASS_WIDTH,
	PASS_HEIGHT,
	PASS_TIMESTAMP_BEGIN,
	PASS_TIMESTAMP_END,
	PASS_DEPTH_LOAD,
	PASS_DEPTH_STORE,
	PASS_DEPTH_STENCIL,
	PASS_STENCIL_LOAD,
	PASS_STENCIL_STORE,
	PASS_COLOR_OPS,
	PASS_COLOR_OP_STRIDE,
	PL_BUFFER_STRIDE,
	PL_TARGETS,
	PASS_DEPTH_CLEAR,
	PASS_STENCIL_CLEAR,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_COLOR_ATTACHMENTS,
];

export function checkMirroredConstants(): void {
	const disagreement: string = wgConstantsDisagreement(
		MIRRORED_CONSTANTS[0],
		MIRRORED_CONSTANTS.length as int32,
	) as string;
	if (disagreement != "") {
		stop(`a constant of constants.ms disagrees with webgpu.h or wgpu.c, ${disagreement}`);
	}
}
