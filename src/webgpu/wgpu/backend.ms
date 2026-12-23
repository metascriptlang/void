import "./lost";
import {
	BindingKind,
	bindingKind,
	compareNative,
	blendFactorNative,
	blendOperationNative,
	stencilOperationNative,
	vertexFormatNative,
	addressModeNative,
	topologyNative,
	FORMAT_COUNT,
	nativeAt,
	textureFormatFacts,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	GPUAdapterInfo,
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPUBlendComponent,
	GPUBuffer,
	GPUBufferDescriptor,
	GPUBufferUsage,
	GPUCommandBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUQuerySet,
	GPUQuerySetDescriptor,
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPUComputePipelineDescriptor,
	GPUDevice,
	GPUExtent3D,
	GPUFeatureName,
	GPUIndexFormat,
	GPUPassTimestampWrites,
	GPUPrimitiveState,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUSampler,
	GPUSamplerDescriptor,
	GPUShaderBinding,
	GPUShaderStage,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUStencilFaceState,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUExternalImage,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	GPU_DRAW_INDEXED_INDIRECT_STRIDE,
	checkedDepthTexelCopy,
	samplerMaxLod,
	checkedTexelBufferLayout,
	checkedTexelWritePitch,
	featureBit,
	stopOnUnportedShaderBindings,
	stopOnUnportedShaderBytecode,
	labelText,
	labelOf,
} from "../types.ms";
import {
	clampedAnisotropy,
	cachedCanvas,
	cachedLimits,
	addressesBinding,
	checkedComputeModule,
	checkedRenderModule,
	entryBytes,
	stencil8Mask,
	boundFacts,
	colorWriteBits,
} from "../validate.ms";
import {
	TextureRecord,
	ViewRecord,
	bindGroupRecords,
	bufferRecords,
	layoutRecords,
	pipelineRecords,
	put,
	querySetRecords,
	record,
	samplerRecords,
	shaderRecords,
	slotIndex,
	slotOf,
	textureRecords,
	vacate,
	viewRecords,
} from "../pool.ms";
import {
	WgBindGroupImpl,
	WgBufferImpl,
	WgLayoutImpl,
	WgModuleImpl,
	WgPipelineImpl,
	WgQuerySetImpl,
	WgSamplerImpl,
	WgTextureImpl,
	WgViewImpl,
	wgBeginComputePass,
	wgBeginEncoder,
	wgBeginOcclusionQuery,
	wgConstantsDisagreement,
	wgCopyBufferToBuffer,
	wgCopyBufferToTexture,
	wgCopyTextureToBuffer,
	wgCopyTextureToTexture,
	wgBeginPass,
	wgCreateBindGroup,
	wgCreateBuffer,
	wgCreateComputePipeline,
	wgCreateLayout,
	wgCreateModule,
	wgCreatePipeline,
	wgCreateQuerySet,
	wgCreateSampler,
	wgCreateTexture,
	wgCreateView,
	wgDispatch,
	wgDispatchIndirect,
	wgDraw,
	wgDrawIndexed,
	wgDrawIndexedIndirect,
	wgEndComputePass,
	wgEndOcclusionQuery,
	wgEndPass,
	wgFinish,
	wgInsertDebugMarker,
	wgLimit,
	wgPopDebugGroup,
	wgPushDebugGroup,
	wgReleaseBindGroup,
	wgReleaseBuffer,
	wgReleaseComputePipeline,
	wgReleaseLayout,
	wgReleaseModule,
	wgReleasePipeline,
	wgReleaseQuerySet,
	wgReleaseSampler,
	wgReleaseTexture,
	wgReleaseView,
	wgAdapterIsFallback,
	wgHasFeature,
	wgResolveQuerySet,
	wgSetBindGroup,
	wgSetBlendConstant,
	wgSetComputeBindGroup,
	wgSetComputePipeline,
	wgSetIndexBuffer,
	wgSetPipeline,
	wgSetScissorRect,
	wgSetStencilReference,
	wgSetViewport,
	wgSetup,
	wgSetVertexBuffer,
	wgShutdown,
	wgSubmit,
	wgTextureNative,
	wgViewFrom,
	wgWriteBuffer,
	wgWriteTexture,
	wgCopyExternalImage,
} from "./wgpu.h";

@passC("--use-port=emdawnwebgpu");
@passL("--use-port=emdawnwebgpu");

export struct NativeEnvironment {
	device: Ptr<void> | null;
	context: Ptr<void> | null;
	colorFormat: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
}
export struct NativeSwapchain {
	width: int32;
	height: int32;
	sampleCount: int32;
	renderView: Ptr<void> | null;
	resolveView: Ptr<void> | null;
	depthStencilView: Ptr<void> | null;
}

const MAX_UNIFORM_WGSL_BINDING = 16;
const MAX_RESOURCE_WGSL_BINDING = 128;

// Values of the WGPU enums in webgpu.h, the emdawnwebgpu port header.
enum WGPUTextureFormat {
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

enum WGPUFeatureName {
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

enum WGPUPrimitiveTopology {
	PointList = 1,
	LineList = 2,
	LineStrip = 3,
	TriangleList = 4,
	TriangleStrip = 5,
}

enum WGPUTextureDimension {
	TwoD = 2,
	ThreeD = 3,
}

enum WGPUTextureViewDimension {
	TwoD = 2,
	TwoDArray = 3,
	Cube = 4,
	CubeArray = 5,
	ThreeD = 6,
}

enum WGPUMipmapFilterMode {
	Nearest = 1,
	Linear = 2,
}

enum WGPUBufferBindingType {
	Storage = 3,
	ReadOnlyStorage = 4,
}

enum WGPUStorageTextureAccess {
	WriteOnly = 2,
	ReadOnly = 3,
	ReadWrite = 4,
}

enum WGPUTextureSampleType {
	Float = 2,
	UnfilterableFloat = 3,
	Sint = 5,
	Uint = 6,
}

enum WGPUSamplerBindingType {
	Filtering = 2,
	NonFiltering = 3,
}

enum WGPUTextureAspect {
	All = 1,
	DepthOnly = 3,
}

enum WGPULoadOp {
	Load = 1,
	Clear = 2,
}

enum WGPUStoreOp {
	Store = 1,
	Discard = 2,
}

enum WGPUVertexStepMode {
	Vertex = 1,
	Instance = 2,
}

enum WGPUCullMode {
	None = 1,
	Front = 2,
	Back = 3,
}

enum WGPUFrontFace {
	CCW = 1,
	CW = 2,
}

enum WGPUCompareFunction {
	Never = 1,
	Less = 2,
	Equal = 3,
	LessEqual = 4,
	Greater = 5,
	NotEqual = 6,
	GreaterEqual = 7,
	Always = 8,
}

enum WGPUBlendFactor {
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

enum WGPUBlendOperation {
	Add = 1,
	Subtract = 2,
	ReverseSubtract = 3,
	Min = 4,
	Max = 5,
}

enum WGPUStencilOperation {
	Keep = 1,
	Zero = 2,
	Replace = 3,
	Invert = 4,
	IncrementClamp = 5,
	DecrementClamp = 6,
	IncrementWrap = 7,
	DecrementWrap = 8,
}

enum WGPUVertexFormat {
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

enum WGPUAddressMode {
	ClampToEdge = 1,
	Repeat = 2,
	MirrorRepeat = 3,
}

enum WGPUFilterMode {
	Nearest = 1,
	Linear = 2,
}

enum WGPUIndexFormat {
	Uint16 = 1,
	Uint32 = 2,
}

enum WGPUColorWriteMask {
	All = 0xF,
}

enum Limit {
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

enum LayoutKind {
	Uniform,
	Texture,
	Sampler,
	StorageBuffer,
	StorageTexture,
}

const LAYOUT_STRIDE = 6;
const PL_BUFFER_COUNT = 0;
const PL_TARGET_COUNT = 1;
const PL_TOPOLOGY = 2;
const PL_STRIP_INDEX_FORMAT = 3;
const PL_CULL_MODE = 4;
const PL_FRONT_FACE = 5;
const PL_SAMPLE_COUNT = 6;
const PL_DEPTH_FORMAT = 7;
const PL_DEPTH_WRITE = 8;
const PL_DEPTH_COMPARE = 9;
const PL_STENCIL_READ_MASK = 10;
const PL_STENCIL_WRITE_MASK = 11;
const PL_DEPTH_BIAS = 12;
const PL_STENCIL_FRONT = 13;
const PL_STENCIL_BACK = 17;
const PL_UNCLIPPED_DEPTH = 21;
const PL_BUFFERS = 22;
const PL_BUFFER_STRIDE = 3 + GPU_MAX_VERTEX_ATTRIBUTES * 3;
const PL_TARGETS = PL_BUFFERS + GPU_MAX_VERTEX_BUFFERS * PL_BUFFER_STRIDE;
const PL_TARGET_STRIDE = 10;
const PL_SIZE = PL_TARGETS + GPU_MAX_COLOR_ATTACHMENTS * PL_TARGET_STRIDE;
const PASS_COLOR_COUNT = 0;
const PASS_WIDTH = 1;
const PASS_HEIGHT = 2;
const PASS_TIMESTAMP_BEGIN = 3;
const PASS_TIMESTAMP_END = 4;
const PASS_DEPTH_LOAD = 5;
const PASS_DEPTH_STORE = 6;
const PASS_DEPTH_STENCIL = 7;
const PASS_STENCIL_LOAD = 8;
const PASS_STENCIL_STORE = 9;
const PASS_COLOR_OPS = 10;
const PASS_COLOR_OP_STRIDE = 3;
const PASS_SIZE = PASS_COLOR_OPS + GPU_MAX_COLOR_ATTACHMENTS * PASS_COLOR_OP_STRIDE;
const PASS_DEPTH_CLEAR = GPU_MAX_COLOR_ATTACHMENTS * 4;
const PASS_STENCIL_CLEAR = PASS_DEPTH_CLEAR + 1;

const NO_BUFFER = null as unknown as Ptr<WgBufferImpl>;
const NO_TEXTURE = null as unknown as Ptr<WgTextureImpl>;
const NO_VIEW = null as unknown as Ptr<WgViewImpl>;
const NO_SAMPLER = null as unknown as Ptr<WgSamplerImpl>;
const NO_BIND_GROUP = null as unknown as Ptr<WgBindGroupImpl>;
const NO_QUERY_SET = null as unknown as Ptr<WgQuerySetImpl>;

struct FormatInfo {
	native: WGPUTextureFormat;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

struct BufferSlot {
	native: Ptr<WgBufferImpl>;
}

struct TextureSlot {
	info: FormatInfo;
	native: Ptr<WgTextureImpl>;
}

struct ViewSlot {
	native: Ptr<WgViewImpl>;
	binding: Ptr<WgViewImpl>;
	swapchainResolve: Ptr<WgViewImpl>;
	dimension: WGPUTextureViewDimension;
}

struct SamplerSlot {
	native: Ptr<WgSamplerImpl>;
}

struct ShaderBinding {
	binding: int32;
	kind: BindingKind;
	visibility: int32;
	bindingType: int32;
	viewDimension: WGPUTextureViewDimension;
	storageFormat: int32;
	size: int32;
	format: GPUTextureFormat | null;
}

struct ShaderSlot {
	vertex: Ptr<WgModuleImpl>;
	fragment: Ptr<WgModuleImpl>;
	compute: Ptr<WgModuleImpl>;
	vertexEntry: string;
	fragmentEntry: string;
	computeEntry: string;
	groupLayouts: Ptr<WgLayoutImpl>[2];
	uniforms: ShaderBinding[GPU_MAX_UNIFORM_BLOCKS];
	uniformCount: int32;
	resources: ShaderBinding[GPU_MAX_BIND_GROUP_ENTRIES];
	resourceCount: int32;
}

struct PipelineSlot {
	shader: uint32;
	native: Ptr<WgPipelineImpl>;
	compute: boolean;
}

struct QuerySetSlot {
	native: Ptr<WgQuerySetImpl>;
}

struct PassState {
	timestampSet: uint32;
	timestampEnd: int32;
	width: int32;
	height: int32;
}

struct ComputeState {
	timestampSet: uint32;
	timestampEnd: int32;
}

struct BindGroupSlot {
	group: int32;
	native: Ptr<WgBindGroupImpl>;
}

let pass: PassState = { timestampEnd: -1 };
let computeBound: ComputeState = { timestampEnd: -1 };
let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export const BACKEND = "wgpu";

export function beginUse(): void {}
export function endUse(): void {}

let buffers: Vec<BufferSlot> = [{}];
let textures: Vec<TextureSlot> = [{}];
let views: Vec<ViewSlot> = [{}];
let samplers: Vec<SamplerSlot> = [{}];
let shaders: Vec<ShaderSlot> = [{}];
let pipelines: Vec<PipelineSlot> = [{}];
let querySets: Vec<QuerySetSlot> = [{}];
let bindGroups: Vec<BindGroupSlot> = [{}];

@noinline function stop(message: string): never {
	console.log(`webgpu wgpu: ${message}`);
	unreachable;
}

@noinline function stopOnMember(member: string, value: string): never {
	console.log(`webgpu wgpu: ${member} '${value}' is not supported`);
	unreachable;
}

@inline function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }

function hasFeature(feature: WGPUFeatureName): boolean { return wgHasFeature(feature as int32) != 0; }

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

function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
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

function compareFunction(compare: string | null, member: string): WGPUCompareFunction {
	return compareNative(COMPARE_FUNCTIONS, compare, member, "wgpu");
}

function cullMode(cull: string): WGPUCullMode {
	return match (cull) {
		"none" => WGPUCullMode.None,
		"front" => WGPUCullMode.Front,
		"back" => WGPUCullMode.Back,
		_ => stopOnMember("primitive.cullMode", cull),
	};
}

function frontFace(face: string): WGPUFrontFace {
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

function blendFactor(factor: string | null, member: string): WGPUBlendFactor {
	return blendFactorNative(BLEND_FACTORS, factor, member, "wgpu");
}

function destinationFactor(factor: string | null, member: string): WGPUBlendFactor {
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

function blendOperation(operation: string, member: string): WGPUBlendOperation {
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

function vertexFormat(format: string): WGPUVertexFormat {
	return vertexFormatNative(VERTEX_FORMATS, format, "vertex attribute format", "wgpu");
}

const PRIMITIVE_TOPOLOGIES: WGPUPrimitiveTopology[] = [
	WGPUPrimitiveTopology.PointList,
	WGPUPrimitiveTopology.LineList,
	WGPUPrimitiveTopology.LineStrip,
	WGPUPrimitiveTopology.TriangleList,
	WGPUPrimitiveTopology.TriangleStrip,
];

function primitiveTopology(topology: string | null): WGPUPrimitiveTopology {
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

function stencilOperation(operation: string, member: string): WGPUStencilOperation {
	return stencilOperationNative(STENCIL_OPERATIONS, operation, member, "wgpu");
}

function mipmapFilterMode(filter: string): WGPUMipmapFilterMode {
	return match (filter) {
		"" | "nearest" => WGPUMipmapFilterMode.Nearest,
		"linear" => WGPUMipmapFilterMode.Linear,
		_ => stopOnMember("GPUSamplerDescriptor.mipmapFilter", filter),
	};
}

function stepMode(mode: string): WGPUVertexStepMode {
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

function addressMode(mode: string, member: string): WGPUAddressMode {
	return addressModeNative(ADDRESS_MODES, mode, member, "wgpu");
}

function filterMode(filter: string, member: string): WGPUFilterMode {
	return match (filter) {
		"" | "nearest" => WGPUFilterMode.Nearest,
		"linear" => WGPUFilterMode.Linear,
		_ => stopOnMember(member, filter),
	};
}

function indexFormat(format: GPUIndexFormat): WGPUIndexFormat {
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

function loadOp(op: string | null, index: int32, field: string): WGPULoadOp {
	const name = op ?? "";
	return match (name) {
		"clear" => WGPULoadOp.Clear,
		"load" => WGPULoadOp.Load,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

function storeOp(op: string | null, index: int32, field: string): WGPUStoreOp {
	const name = op ?? "";
	return match (name) {
		"store" => WGPUStoreOp.Store,
		"discard" => WGPUStoreOp.Discard,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

function sampleType(sample: string): WGPUTextureSampleType {
	return match (sample) {
		"" | "float" => WGPUTextureSampleType.Float,
		"unfilterable-float" => WGPUTextureSampleType.UnfilterableFloat,
		"sint" => WGPUTextureSampleType.Sint,
		"uint" => WGPUTextureSampleType.Uint,
		_ => stopOnMember("GPUShaderBinding.sampleType", sample),
	};
}

function bindingViewDimension(dimension: string): WGPUTextureViewDimension {
	return match (dimension) {
		"" | "2d" => WGPUTextureViewDimension.TwoD,
		"2d-array" => WGPUTextureViewDimension.TwoDArray,
		"cube" => WGPUTextureViewDimension.Cube,
		"cube-array" => WGPUTextureViewDimension.CubeArray,
		"3d" => WGPUTextureViewDimension.ThreeD,
		_ => stopOnMember("GPUShaderBinding.viewDimension", dimension),
	};
}

function samplerType(sampler: string): WGPUSamplerBindingType {
	return match (sampler) {
		"filtering" => WGPUSamplerBindingType.Filtering,
		"non-filtering" => WGPUSamplerBindingType.NonFiltering,
		_ => stopOnMember("GPUShaderBinding.samplerType", sampler),
	};
}

function storageBufferType(type: string): WGPUBufferBindingType {
	return match (type) {
		"storage" => WGPUBufferBindingType.Storage,
		"read-only-storage" => WGPUBufferBindingType.ReadOnlyStorage,
		_ => stopOnMember("GPUShaderBinding.bufferType", type),
	};
}

function storageAccess(access: string): WGPUStorageTextureAccess {
	return match (access) {
		"write-only" => WGPUStorageTextureAccess.WriteOnly,
		"read-only" => WGPUStorageTextureAccess.ReadOnly,
		"read-write" => WGPUStorageTextureAccess.ReadWrite,
		_ => stopOnMember("GPUShaderBinding.storageAccess", access),
	};
}

function bindingType(binding: GPUShaderBinding, kind: BindingKind): int32 {
	return match (kind) {
		BindingKind.Uniform => 0,
		BindingKind.Texture => sampleType(binding.sampleType ?? "") as int32,
		BindingKind.Sampler => samplerType(binding.samplerType ?? "filtering") as int32,
		BindingKind.StorageBuffer => storageBufferType(binding.bufferType ?? "") as int32,
		BindingKind.StorageTexture => storageAccess(binding.storageAccess ?? "") as int32,
	};
}

function storageCapable(native: WGPUTextureFormat): boolean {
	return match (native) {
		WGPUTextureFormat.BGRA8Unorm => hasFeature(WGPUFeatureName.BGRA8UnormStorage),
		WGPUTextureFormat.RGBA8Unorm | WGPUTextureFormat.RGBA8Uint | WGPUTextureFormat.RGBA8Sint => true,
		WGPUTextureFormat.RGBA16Uint | WGPUTextureFormat.RGBA16Float => true,
		WGPUTextureFormat.R32Uint | WGPUTextureFormat.R32Float => true,
		WGPUTextureFormat.RG32Float | WGPUTextureFormat.RGBA32Float => true,
		_ => false,
	};
}

function storageFormatOf(format: GPUTextureFormat | null, member: string): WGPUTextureFormat {
	if (format == null) { stop(`${member} is required for a storage-texture binding`); }
	const name: string = format;
	const info = formatInfo(format, member);
	if (!storageCapable(info.native)) { stop(`${member} '${name}' is not a WebGPU storage texture format (bgra8unorm needs the device feature bgra8unorm-storage)`); }
	return info.native;
}

function checkMirroredConstants(): void {
	const values: int32[] = [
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
		WGPUTextureSampleType.Sint as int32,
		WGPUTextureSampleType.Uint as int32,
		WGPUSamplerBindingType.Filtering as int32,
		WGPUSamplerBindingType.NonFiltering as int32,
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
	const disagreement: string = wgConstantsDisagreement(values[0], values.length as int32) as string;
	if (disagreement != "") { stop(`a constant of backend.ms disagrees with webgpu.h or wgpu.c, ${disagreement}`); }
}

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device === null) {
		stop("requestDevice needs the WGPUDevice the window created");
	}
	checkMirroredConstants();
	if (wgSetup(environment.device) == 0) { stop("the WGPUDevice gave no queue or no limits"); }
	isFallbackAdapter = wgAdapterIsFallback() == 1;
	const sampleCount = cachedCanvas().sampleCount;
	if (sampleCount != 1 && sampleCount != 4) { stopOnMember("NativeEnvironment.sampleCount", `${sampleCount}`); }
	return { id: 1, queue: { id: 1 } };
}

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	adoptSwapchainTexture(color, "NativeEnvironment.colorFormat");
	if (depth != 0) { adoptSwapchainTexture(depth, "NativeEnvironment.depthFormat"); }
}

function adoptSwapchainTexture(id: uint32, member: string): void {
	put(textures, id, { info: formatInfo(textureRecords.record(id).format, member), native: NO_TEXTURE });
	put(views, textureRecords.record(id).swapchainView, { native: NO_VIEW, binding: NO_VIEW, swapchainResolve: NO_VIEW });
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	formatInfo(format, "formatRenderable format");
	return true;
}

export function shutdown(): void {
	wgShutdown();
}

let isFallbackAdapter = false;

export function adapterInfo(): GPUAdapterInfo {
	return { backend: "webgpu", originTopLeft: true, depthZeroToOne: true, device: "", isFallbackAdapter };
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	const usage = descriptor.usage;
	if (has(usage, (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.MAP_WRITE as int32))) {
		stop("GPUBufferUsage MAP_READ and MAP_WRITE are not ported to wgpu: mapAsync completes in the browser's event loop and cannot block here without ASYNCIFY or JSPI");
	}
	const native = wgCreateBuffer(descriptor.size, usage, labelText(descriptor.label));
	if (native == null) { stop(`wgpuDeviceCreateBuffer failed for ${labelOf(descriptor.label)}`); }
	const slot: BufferSlot = { native: native };
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	const index = bufferRecords.slotIndex(buffer.id);
	wgReleaseBuffer(buffers[index].native);
	vacate(buffers, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	wgWriteBuffer(buffers[bufferRecords.slotIndex(buffer.id)].native, offset, data[0], bytes);
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	if (has(descriptor.usage, GPUTextureUsage.STORAGE_BINDING as int32)) { storageFormatOf(descriptor.format, "GPUTextureDescriptor.format"); }
	const width = texture.width;
	const height = texture.height;
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") { stopOnMember("GPUTextureDescriptor.dimension", dimension); }
	const volume = texture.volume;
	const layers = texture.layers;
	const mipLevels = texture.mipLevels;
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`);
	}
	// Not every browser knows the bit, and leaving it off changes only the memory the texture takes.
	const usage = texture.usage & ~(GPUTextureUsage.TRANSIENT_ATTACHMENT as int32);
	const attachment = has(usage, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	if (sampleCount > 1 && has(usage, GPUTextureUsage.STORAGE_BINDING as int32)) { stop("a multisampled texture cannot be STORAGE_BINDING"); }
	if (attachment && info.native == WGPUTextureFormat.RG11B10Ufloat && !hasFeature(WGPUFeatureName.RG11B10UfloatRenderable)) {
		stop("rg11b10ufloat as RENDER_ATTACHMENT needs the device feature rg11b10ufloat-renderable, which this device was not created with");
	}
	const label = labelText(descriptor.label);
	const native = wgCreateTexture(
		width,
		height,
		layers,
		mipLevels,
		(volume ? WGPUTextureDimension.ThreeD : WGPUTextureDimension.TwoD) as int32,
		info.native as int32,
		usage,
		sampleCount,
		label,
	);
	if (native == null) { stop(`wgpuDeviceCreateTexture failed for ${labelOf(descriptor.label)}`); }
	put(textures, texture.id, { info: info, native: native });
}

export function destroyTexture(texture: GPUTexture): void {
	const index = textureRecords.slotIndex(texture.id);
	wgReleaseTexture(textures[index].native);
	vacate(textures, texture.id);
}

export function nativeTexture(texture: GPUTexture): Ptr<void> {
	return wgTextureNative(textures[textureRecords.slotIndex(texture.id)].native);
}

export function copyExternalImageToTexture(source: GPUExternalImage, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const native = textures[textureRecords.slotIndex(destination.texture.id)].native;
	wgCopyExternalImage(source.id, native, destination.mipLevel, destination.origin.x, destination.origin.y, destination.origin.z, size.width, size.height);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (!has(textureRecords.slots[index].usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${destination.texture.id}, created without COPY_DST`);
	}
	const info = textures[index].info;
	const mip = destination.mipLevel;
	const mips = textureRecords.slots[index].mipLevels;
	const depth = textureRecords.slots[index].volume && mip >= 0 && mip < mips ? Math.max(1, textureRecords.slots[index].layers >> mip) : textureRecords.slots[index].layers;
	const bytesPerRow = checkedTexelWritePitch(
		textureRecords.slots[index].width,
		textureRecords.slots[index].height,
		mips,
		depth,
		info.blockBytes,
		info.blockSide,
		bytes,
		destination,
		layout,
		size,
	);
	wgWriteTexture(
		textures[index].native,
		data[0],
		bytes,
		layout.offset,
		bytesPerRow,
		layout.rowsPerImage == 0 ? size.height / info.blockSide : layout.rowsPerImage,
		mip,
		destination.origin.x,
		destination.origin.y,
		destination.origin.z,
		size.width,
		size.height,
		size.depthOrArrayLayers,
	);
}

function viewDimensionOf(name: string): WGPUTextureViewDimension {
	return match (name) {
		"2d" => WGPUTextureViewDimension.TwoD,
		"2d-array" => WGPUTextureViewDimension.TwoDArray,
		"cube" => WGPUTextureViewDimension.Cube,
		"cube-array" => WGPUTextureViewDimension.CubeArray,
		"3d" => WGPUTextureViewDimension.ThreeD,
		_ => stopOnMember("GPUTextureViewDescriptor.dimension", name),
	};
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	const t = textureRecords.slotIndex(view.texture);
	const info = textures[t].info;
	const label = labelText(descriptor.label);
	const baseMip = view.baseMip;
	const mipCount = view.mipCount;
	const baseLayer = view.baseLayer;
	const layerCount = view.layerCount;
	const dimension = viewDimensionOf(view.dimension);
	const native = wgCreateView(textures[t].native, WGPUTextureAspect.All as int32, dimension as int32, baseMip, mipCount, baseLayer, layerCount, label);
	if (native == null) { stop(`wgpuTextureCreateView failed for ${labelOf(descriptor.label)}`); }
	let binding = NO_VIEW;
	if (has(textureRecords.slots[t].usage, GPUTextureUsage.TEXTURE_BINDING as int32)) {
		binding = native;
		if (info.stencil) {
			binding = wgCreateView(textures[t].native, WGPUTextureAspect.DepthOnly as int32, dimension as int32, baseMip, mipCount, baseLayer, layerCount, label);
		}
		if (binding == null) {
			stop(`wgpuTextureCreateView (depth aspect) failed for ${labelOf(descriptor.label)}`);
		}
	}
	put(views, view.id, { native: native, binding: binding, swapchainResolve: NO_VIEW, dimension: dimension });
}

export function destroyView(view: GPUTextureView): void {
	const index = viewRecords.slotIndex(view.id);
	if (views[index].binding != views[index].native) { wgReleaseView(views[index].binding); }
	wgReleaseView(views[index].native);
	vacate(views, view.id);
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.renderView === null) { stop("the native swapchain has no render view"); }
	const v = viewRecords.slotIndex(textureRecords.slots[textureRecords.slotIndex(swapchainColor)].swapchainView);
	views[v].native = wgViewFrom(swapchain.renderView);
	views[v].swapchainResolve = wgViewFrom(swapchain.resolveView);
	if (swapchainDepth != 0) {
		if (swapchain.depthStencilView === null) {
			stop("the canvas has a depth format and the swapchain no depth view");
		}
		const d = viewRecords.slotIndex(textureRecords.slots[textureRecords.slotIndex(swapchainDepth)].swapchainView);
		views[d].native = wgViewFrom(swapchain.depthStencilView);
	}
}

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	const magFilter = filterMode(descriptor.magFilter ?? "", "GPUSamplerDescriptor.magFilter");
	const minFilter = filterMode(descriptor.minFilter ?? "", "GPUSamplerDescriptor.minFilter");
	const mipmapFilter = mipmapFilterMode(descriptor.mipmapFilter ?? "");
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	const compare = descriptor.compare;
	const native = wgCreateSampler(
		addressMode(descriptor.addressModeU ?? "", "GPUSamplerDescriptor.addressModeU") as int32,
		addressMode(descriptor.addressModeV ?? "", "GPUSamplerDescriptor.addressModeV") as int32,
		addressMode(descriptor.addressModeW ?? "", "GPUSamplerDescriptor.addressModeW") as int32,
		magFilter as int32,
		minFilter as int32,
		mipmapFilter as int32,
		descriptor.lodMinClamp,
		maxLod,
		compare == null ? 0 : compareFunction(compare, "GPUSamplerDescriptor.compare") as int32,
		clampedAnisotropy(descriptor.maxAnisotropy),
		labelText(descriptor.label),
	);
	if (native == null) { stop(`wgpuDeviceCreateSampler failed for ${labelOf(descriptor.label)}`); }
	put(samplers, id, { native: native });
}

export function destroySampler(sampler: GPUSampler): void {
	const index = samplerRecords.slotIndex(sampler.id);
	wgReleaseSampler(samplers[index].native);
	vacate(samplers, sampler.id);
}

function entryPoint(name: string): string { return name == "" ? "main" : name; }

function createModule(code: string, label: string | null): Ptr<WgModuleImpl> {
	const module = wgCreateModule(code, labelText(label));
	if (module == null) { stop(`wgpuDeviceCreateShaderModule failed for ${labelOf(label)}`); }
	return module;
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	stopOnUnportedShaderBindings("wgpu", descriptor);
	stopOnUnportedShaderBytecode("wgpu", descriptor);
	const compute = descriptor.computeCode != "";
	let slot: ShaderSlot = {};
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName == null) { continue; }
		const kind = bindingKind(kindName, "wgpu");
		const native: ShaderBinding = {
			binding: descriptor.bindings[i].binding,
			kind: kind,
			visibility: descriptor.bindings[i].visibility,
			bindingType: bindingType(descriptor.bindings[i], kind),
			viewDimension: bindingViewDimension(descriptor.bindings[i].viewDimension ?? ""),
			storageFormat: kind == BindingKind.StorageTexture ? storageFormatOf(descriptor.bindings[i].storageFormat, "GPUShaderBinding.storageFormat") as int32 : 0,
			size: descriptor.bindings[i].size,
			format: descriptor.bindings[i].storageFormat,
		};
		checkBinding(native, descriptor.bindings[i].group);
		if (kind == BindingKind.Uniform) {
			slot.uniforms[slot.uniformCount] = native;
			slot.uniformCount += 1;
		} else {
			if (slot.resourceCount == GPU_MAX_BIND_GROUP_ENTRIES) {
				stop(`shader ${labelOf(descriptor.label)} has over ${GPU_MAX_BIND_GROUP_ENTRIES} resource bindings (binding ${native.binding})`);
			}
			slot.resources[slot.resourceCount] = native;
			slot.resourceCount += 1;
		}
	}
	if (compute) {
		slot.compute = createModule(descriptor.computeCode, descriptor.label);
		slot.computeEntry = entryPoint(descriptor.computeEntryPoint);
	} else {
		slot.vertex = createModule(descriptor.vertexCode, descriptor.label);
		slot.fragment = createModule(descriptor.fragmentCode, descriptor.label);
		slot.vertexEntry = entryPoint(descriptor.vertexEntryPoint);
		slot.fragmentEntry = entryPoint(descriptor.fragmentEntryPoint);
	}
	const uniformEntries = new Array<int32>(GPU_MAX_SHADER_BINDINGS * LAYOUT_STRIDE);
	for (let u = 0; u < slot.uniformCount; u++) {
		const binding = slot.uniforms[u];
		packLayoutEntry(uniformEntries, u, binding.binding, binding.visibility, LayoutKind.Uniform, 0, WGPUTextureViewDimension.TwoD, 0);
	}
	slot.groupLayouts[GPU_UNIFORM_GROUP] = wgCreateLayout(uniformEntries[0], slot.uniformCount, labelText(descriptor.label));
	const resourceEntries = new Array<int32>(GPU_MAX_SHADER_BINDINGS * LAYOUT_STRIDE);
	for (let r = 0; r < slot.resourceCount; r++) {
		const binding = slot.resources[r];
		const layoutKind = match (binding.kind) {
			BindingKind.Texture => LayoutKind.Texture,
			BindingKind.Sampler => LayoutKind.Sampler,
			BindingKind.StorageBuffer => LayoutKind.StorageBuffer,
			BindingKind.StorageTexture => LayoutKind.StorageTexture,
			BindingKind.Uniform => LayoutKind.Uniform,
		};
		packLayoutEntry(resourceEntries, r, binding.binding, binding.visibility, layoutKind, binding.bindingType, binding.viewDimension, binding.storageFormat);
	}
	slot.groupLayouts[GPU_RESOURCE_GROUP] = wgCreateLayout(resourceEntries[0], slot.resourceCount, labelText(descriptor.label));
	const uniformLayout = slot.groupLayouts[GPU_UNIFORM_GROUP];
	if (uniformLayout == null || slot.groupLayouts[GPU_RESOURCE_GROUP] == null) {
		stop(`wgpuDeviceCreateBindGroupLayout failed for ${labelOf(descriptor.label)}`);
	}
	put(shaders, id, slot);
}

function packLayoutEntry(
	entries: int32[],
	index: int32,
	binding: int32,
	visibility: int32,
	kind: LayoutKind,
	bindingType: int32,
	viewDimension: WGPUTextureViewDimension,
	storageFormat: int32,
): void {
	const at = index * LAYOUT_STRIDE;
	entries[at] = binding;
	entries[at + 1] = visibility;
	entries[at + 2] = kind as int32;
	entries[at + 3] = bindingType;
	entries[at + 4] = viewDimension as int32;
	entries[at + 5] = storageFormat;
}

@noinline function checkBinding(native: ShaderBinding, group: int32): void {
	const uniform = native.kind == BindingKind.Uniform;
	const kind = native.kind.toString();
	const limit = uniform ? MAX_UNIFORM_WGSL_BINDING : MAX_RESOURCE_WGSL_BINDING;
	if (native.binding < 0 || native.binding >= limit) {
		const last = limit - 1;
		const binding = native.binding;
		stop(`shader binding ${binding} is outside the WGSL group ${group} range 0..${last}`);
	}
	const writable = (native.kind == BindingKind.StorageBuffer && native.bindingType == (WGPUBufferBindingType.Storage as int32))
		|| (native.kind == BindingKind.StorageTexture && native.bindingType != (WGPUStorageTextureAccess.ReadOnly as int32));
	if (writable && (native.visibility & (GPUShaderStage.VERTEX as int32)) != 0) {
		stop(`shader binding ${native.binding} is writable storage in the vertex stage, which WebGPU does not allow`);
	}
	if (native.kind == BindingKind.StorageTexture && (native.viewDimension == WGPUTextureViewDimension.Cube || native.viewDimension == WGPUTextureViewDimension.CubeArray)) {
		stop(`shader binding ${native.binding} is a storage texture with a cube viewDimension, which WebGPU does not allow`);
	}
}

export function destroyShaderModule(module: GPUShaderModule): void {
	const index = shaderRecords.slotIndex(module.id);
	wgReleaseModule(shaders[index].vertex);
	wgReleaseModule(shaders[index].fragment);
	wgReleaseModule(shaders[index].compute);
	wgReleaseLayout(shaders[index].groupLayouts[GPU_UNIFORM_GROUP]);
	wgReleaseLayout(shaders[index].groupLayouts[GPU_RESOURCE_GROUP]);
	vacate(shaders, module.id);
}

// Pipelines are made at createRenderPipeline here, so no draw waits for one.
export function askRenderPipeline(_descriptor: GPURenderPipelineDescriptor): int32 { return 0; }

export function startAskedPipelines(): void {}

export function renderPipelineWaits(_ticket: int32): boolean { return false; }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute != null);
	const state = new Array<int32>(PL_SIZE);
	let depthBias: float64[2] = [0, 0];
	const topology = primitiveTopology(descriptor.primitive.topology);
	const stripIndexFormat = stripIndexFormatOf(descriptor.primitive);
	state[PL_BUFFER_COUNT] = describeVertexBuffers(descriptor, state);
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat != null) {
		const info = formatInfo(depthFormat, "depthStencil.format");
		if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
		const ds = descriptor.depthStencil;
		state[PL_DEPTH_FORMAT] = info.native as int32;
		state[PL_DEPTH_WRITE] = ds.depthWriteEnabled ? 1 : 0;
		state[PL_DEPTH_COMPARE] = compareFunction(ds.depthCompare, "depthStencil.depthCompare") as int32;
		state[PL_STENCIL_READ_MASK] = stencil8Mask(ds.stencilReadMask);
		state[PL_STENCIL_WRITE_MASK] = stencil8Mask(ds.stencilWriteMask);
		state[PL_DEPTH_BIAS] = ds.depthBias;
		depthBias[0] = ds.depthBiasSlopeScale;
		depthBias[1] = ds.depthBiasClamp;
		packStencilFace(state, PL_STENCIL_FRONT, ds.stencilFront, "depthStencil.stencilFront");
		packStencilFace(state, PL_STENCIL_BACK, ds.stencilBack, "depthStencil.stencilBack");
	}
	state[PL_TARGET_COUNT] = describeColorTargets(descriptor, state);
	state[PL_TOPOLOGY] = topology as int32;
	state[PL_STRIP_INDEX_FORMAT] = stripIndexFormat;
	state[PL_CULL_MODE] = cullMode(descriptor.primitive.cullMode ?? "none") as int32;
	state[PL_FRONT_FACE] = frontFace(descriptor.primitive.frontFace ?? "ccw") as int32;
	state[PL_UNCLIPPED_DEPTH] = descriptor.primitive.unclippedDepth ? 1 : 0;
	state[PL_SAMPLE_COUNT] = descriptor.multisample.count;
	const native = wgCreatePipeline(
		shaders[s].vertex,
		shaders[s].vertexEntry,
		shaders[s].fragment,
		shaders[s].fragmentEntry,
		shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
		shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
		state[0],
		depthBias[0],
		labelText(descriptor.label),
	);
	if (native == null) {
		stop(`wgpuDeviceCreateRenderPipeline failed for ${labelOf(descriptor.label)}`);
	}
	const slot: PipelineSlot = {
		shader: descriptor.vertex.module.id,
		native: native,
	};
	put(pipelines, id, slot);
}

function packStencilFace(state: int32[], at: int32, face: GPUStencilFaceState, member: string): void {
	state[at] = compareFunction(face.compare, `${member}.compare`) as int32;
	state[at + 1] = stencilOperation(face.failOp ?? "", `${member}.failOp`) as int32;
	state[at + 2] = stencilOperation(face.depthFailOp ?? "", `${member}.depthFailOp`) as int32;
	state[at + 3] = stencilOperation(face.passOp ?? "", `${member}.passOp`) as int32;
}

function stripIndexFormatOf(state: GPUPrimitiveState): int32 {
	const format = state.stripIndexFormat;
	if (format == null) { return 0; }
	return indexFormat(format) as int32;
}

function describeVertexBuffers(descriptor: GPURenderPipelineDescriptor, state: int32[]): int32 {
	let count = 0;
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const stride = descriptor.vertex.buffers[b].arrayStride;
		let used = stride != 0;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			if (descriptor.vertex.buffers[b].attributes[a].format != null) { used = true; }
		}
		if (!used) { continue; }
		const at = PL_BUFFERS + b * PL_BUFFER_STRIDE;
		state[at] = stride;
		state[at + 1] = stepMode(descriptor.vertex.buffers[b].stepMode ?? "vertex") as int32;
		let attributes = 0;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const to = at + 3 + attributes * 3;
			state[to] = vertexFormat(format) as int32;
			state[to + 1] = descriptor.vertex.buffers[b].attributes[a].offset;
			state[to + 2] = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			attributes += 1;
		}
		state[at + 2] = attributes;
		count = b + 1;
	}
	return count;
}

function describeColorTargets(descriptor: GPURenderPipelineDescriptor, state: int32[]): int32 {
	let count = 0;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		const member = `fragment.targets[${i}].format`;
		const info = formatInfo(format, member);
		if (info.depth) { stopOnMember(member, format); }
		const float32 = info.native == WGPUTextureFormat.R32Float || info.native == WGPUTextureFormat.RG32Float || info.native == WGPUTextureFormat.RGBA32Float;
		if (float32 && descriptor.fragment.targets[i].blendEnabled && !hasFeature(WGPUFeatureName.Float32Blendable)) {
			stop(`fragment.targets[${i}] blends a ${format} target, which needs the device feature float32-blendable`);
		}
		const color: GPUBlendComponent = descriptor.fragment.targets[i].blend.color;
		const alpha: GPUBlendComponent = descriptor.fragment.targets[i].blend.alpha;
		const writeMask = descriptor.fragment.targets[i].writeMask;
		const at = PL_TARGETS + i * PL_TARGET_STRIDE;
		state[at] = info.native as int32;
		state[at + 1] = descriptor.fragment.targets[i].blendEnabled ? 1 : 0;
		state[at + 2] = blendOperation(color.operation ?? "", "blend.color.operation") as int32;
		state[at + 3] = blendFactor(color.srcFactor, "blend.color.srcFactor") as int32;
		state[at + 4] = destinationFactor(color.dstFactor, "blend.color.dstFactor") as int32;
		state[at + 5] = blendOperation(alpha.operation ?? "", "blend.alpha.operation") as int32;
		state[at + 6] = blendFactor(alpha.srcFactor, "blend.alpha.srcFactor") as int32;
		state[at + 7] = destinationFactor(alpha.dstFactor, "blend.alpha.dstFactor") as int32;
		state[at + 9] = colorWriteBits(writeMask);
		count = i + 1;
	}
	return count;
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	const index = pipelineRecords.slotIndex(pipeline.id);
	if (pipelines[index].compute) {
		wgReleaseComputePipeline(pipelines[index].native);
	} else {
		wgReleasePipeline(pipelines[index].native);
	}
	vacate(pipelines, pipeline.id);
}

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const l = layoutRecords.slotIndex(descriptor.layout.id);
	const group = layoutRecords.slots[l].group;
	const shader = shaderRecords.slotIndex(pipelines[pipelineRecords.slotIndex(layoutRecords.slots[l].pipeline)].shader);
	let slot: BindGroupSlot = { group: group };
	let count = 0;
	let bindings: int32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	let entryBuffers: Ptr<WgBufferImpl>[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_BUFFER];
	let ranges: int64[GPU_MAX_BIND_GROUP_ENTRIES * 2] = [0];
	let entryViews: Ptr<WgViewImpl>[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_VIEW];
	let entrySamplers: Ptr<WgSamplerImpl>[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_SAMPLER];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0) {
			continue;
		}
		if (entry.buffer.id != 0) {
			const buffer = buffers[bufferRecords.slotIndex(entry.buffer.id)].native;
			if (group == GPU_UNIFORM_GROUP) {
				const size = uniformEntrySize(shader, entry);
				entryBuffers[count] = buffer;
				ranges[count * 2] = entry.offset;
				ranges[count * 2 + 1] = size;
			} else {
				const size = storageEntrySize(entry);
				entryBuffers[count] = buffer;
				ranges[count * 2] = entry.offset;
				ranges[count * 2 + 1] = size;
			}
		} else if (entry.textureView.id != 0) {
			const v = viewRecords.slotIndex(entry.textureView.id);
			const r = resourceIndex(shader, group, entry.binding);
			if (r >= 0 && shaders[shader].resources[r].kind == BindingKind.StorageTexture) {
				entryViews[count] = storageView(shader, r, v, entry.binding);
			} else {
				entryViews[count] = views[v].binding;
			}
		} else {
			const sampler = samplers[samplerRecords.slotIndex(entry.sampler.id)].native;
			entrySamplers[count] = sampler;
		}
		bindings[count] = entry.binding;
		count += 1;
	}
	slot.native = wgCreateBindGroup(
		shaders[shader].groupLayouts[group],
		count,
		bindings[0],
		entryBuffers[0],
		ranges[0],
		entryViews[0],
		entrySamplers[0],
		labelText(descriptor.label),
	);
	if (slot.native == null) {
		stop(`wgpuDeviceCreateBindGroup failed for ${labelOf(descriptor.label)}`);
	}
	put(bindGroups, id, slot);
}

function uniformEntrySize(shader: int32, entry: GPUBindGroupEntry): int64 {
	for (let u = 0; u < shaders[shader].uniformCount; u++) {
		const binding = shaders[shader].uniforms[u];
		if (addressesBinding(GPU_UNIFORM_GROUP, entry.binding, binding.binding, BindingKind.Uniform)) {
			return entry.size == 0 ? binding.size as int64 : entry.size;
		}
	}
	stop(`bind group entry ${entry.binding} (Uniform) is not a binding of the pipeline's shader`);
}

function resourceIndex(shader: int32, group: int32, binding: int32): int32 {
	for (let r = 0; r < shaders[shader].resourceCount; r++) {
		const resource = shaders[shader].resources[r];
		if (addressesBinding(group, binding, resource.binding, resource.kind)) { return r; }
	}
	return -1;
}

function storageEntrySize(entry: GPUBindGroupEntry): int64 {
	return entryBytes(entry, bufferRecords.record(entry.buffer.id).size);
}

function storageView(shader: int32, r: int32, v: int32, binding: int32): Ptr<WgViewImpl> {
	const expected = shaders[shader].resources[r];
	if (views[v].dimension != expected.viewDimension) {
		stop(`bind group entry ${binding}: the view dimension ${views[v].dimension} differs from the shader's ${expected.viewDimension}`);
	}
	return views[v].native;
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	const index = bindGroupRecords.slotIndex(bindGroup.id);
	wgReleaseBindGroup(bindGroups[index].native);
	vacate(bindGroups, bindGroup.id);
}

export function createCommandEncoder(): GPUCommandEncoder {
	if (wgBeginEncoder() == 0) { stop("wgpuDeviceCreateCommandEncoder failed"); }
	return { id: 1 };
}

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	if (wgFinish() == 0) { stop("wgpuCommandEncoderFinish failed"); }
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	wgSubmit();
}

export function beginRenderPass(
	encoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	const occlusionId = descriptor.occlusionQuerySet.id;
	pass.width = extent.width;
	pass.height = extent.height;
	let count = 0;
	let ints: int32[PASS_SIZE] = [0];
	let reals: float64[PASS_STENCIL_CLEAR + 1] = [0];
	let colorViews: Ptr<WgViewImpl>[GPU_MAX_COLOR_ATTACHMENTS] = [NO_VIEW, NO_VIEW, NO_VIEW, NO_VIEW];
	let resolveViews: Ptr<WgViewImpl>[GPU_MAX_COLOR_ATTACHMENTS] = [NO_VIEW, NO_VIEW, NO_VIEW, NO_VIEW];
	let depthNative = NO_VIEW;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		const op = PASS_COLOR_OPS + i * PASS_COLOR_OP_STRIDE;
		ints[op + 2] = -1;
		if (attachment.view.id == 0) { continue; }
		const v = viewRecords.slotIndex(attachment.view.id);
		const slice = attachment.depthSlice;
		let resolve = views[v].swapchainResolve;
		if (attachment.resolveTarget.id != 0) { resolve = views[viewRecords.slotIndex(attachment.resolveTarget.id)].native; }
		const color = attachment.clearValue;
		colorViews[i] = views[v].native;
		resolveViews[i] = resolve;
		ints[op] = loadOp(attachment.loadOp, i, "loadOp") as int32;
		ints[op + 1] = storeOp(attachment.storeOp, i, "storeOp") as int32;
		ints[op + 2] = views[v].dimension == WGPUTextureViewDimension.ThreeD ? slice : -1;
		reals[i * 4] = color.r;
		reals[i * 4 + 1] = color.g;
		reals[i * 4 + 2] = color.b;
		reals[i * 4 + 3] = color.a;
		count = i + 1;
	}
	const depthView = descriptor.depthStencilAttachment.view.id;
	if (depthView != 0) {
		const v = viewRecords.slotIndex(depthView);
		const info = textures[textureRecords.slotIndex(viewRecords.slots[v].texture)].info;
		const depth = descriptor.depthStencilAttachment;
		depthNative = views[v].native;
		ints[PASS_DEPTH_LOAD] = loadOp(depth.depthLoadOp, -1, "depthLoadOp") as int32;
		ints[PASS_DEPTH_STORE] = storeOp(depth.depthStoreOp, -1, "depthStoreOp") as int32;
		ints[PASS_DEPTH_STENCIL] = info.stencil ? 1 : 0;
		reals[PASS_DEPTH_CLEAR] = depth.depthClearValue;
		if (info.stencil) {
			ints[PASS_STENCIL_LOAD] = loadOp(depth.stencilLoadOp, -1, "stencilLoadOp") as int32;
			ints[PASS_STENCIL_STORE] = storeOp(depth.stencilStoreOp, -1, "stencilStoreOp") as int32;
			reals[PASS_STENCIL_CLEAR] = depth.stencilClearValue as float64;
		}
	}
	const writes = descriptor.timestampWrites;
	ints[PASS_COLOR_COUNT] = count;
	ints[PASS_WIDTH] = pass.width;
	ints[PASS_HEIGHT] = pass.height;
	ints[PASS_TIMESTAMP_BEGIN] = writes.beginningOfPassWriteIndex;
	ints[PASS_TIMESTAMP_END] = writes.endOfPassWriteIndex;
	if (wgBeginPass(
		colorViews[0],
		resolveViews[0],
		depthNative,
		ints[0],
		reals[0],
		labelText(descriptor.label),
		occlusionId == 0 ? NO_QUERY_SET : querySets[querySetRecords.slotIndex(occlusionId)].native,
		timestampNative(writes),
	) == 0) {
		stop("wgpuCommandEncoderBeginRenderPass failed");
	}
	pass.timestampSet = writes.querySet.id;
	pass.timestampEnd = writes.endOfPassWriteIndex;
	return { id: 1 };
}

export function endPass(): void {
	wgEndPass();
}

@inline export function setPipeline(pipeline: GPURenderPipeline): void {
	const p = pipelineRecords.slotIndex(pipeline.id);
	wgSetPipeline(pipelines[p].native);
}

@inline export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	wgSetVertexBuffer(slot, buffers[bufferRecords.slotIndex(buffer.id)].native, offset);
}

@inline export function setIndexBuffer(
	buffer: GPUBuffer,
	format: GPUIndexFormat,
	offset: int64,
): void {
	wgSetIndexBuffer(buffers[bufferRecords.slotIndex(buffer.id)].native, indexFormat(format) as int32, offset);
}

export function setBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	stageBindGroup(index, bindGroup, dynamicOffsets, false);
}

function stageBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
	compute: boolean,
): void {
	let offsets: uint32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	if (bindGroup.id == 0) {
		if (compute) {
			wgSetComputeBindGroup(index, NO_BIND_GROUP, 0, offsets[0]);
		} else {
			wgSetBindGroup(index, NO_BIND_GROUP, 0, offsets[0]);
		}
		return;
	}
	const g = bindGroupRecords.slotIndex(bindGroup.id);
	for (let i = 0; i < bindGroupRecords.slots[g].dynamicCount; i++) { offsets[i] = dynamicOffsets[i]; }
	if (compute) {
		wgSetComputeBindGroup(index, bindGroups[g].native, bindGroupRecords.slots[g].dynamicCount, offsets[0]);
	} else {
		wgSetBindGroup(index, bindGroups[g].native, bindGroupRecords.slots[g].dynamicCount, offsets[0]);
	}
}

@inline export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	wgSetScissorRect(x, y, width, height);
}

export function setViewport(x: float32, y: float32, width: float32, height: float32, minDepth: float32, maxDepth: float32): void {
	wgSetViewport(x, y, width, height, minDepth, maxDepth);
}

export function setBlendConstant(color: GPUColor): void {
	wgSetBlendConstant(color.r, color.g, color.b, color.a);
}

export function setStencilReference(reference: uint32): void {
	wgSetStencilReference(reference);
}

@inline export function draw(
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	wgDraw(vertexCount, instanceCount, firstVertex, firstInstance);
}

@inline export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	wgDrawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	const native = buffers[slotOf(buffer.id)].native;
	for (let i = 0; i < drawCount; i++) { wgDrawIndexedIndirect(native, offset + (i as int64) * GPU_DRAW_INDEXED_INDIRECT_STRIDE); }
}

function copyableTexture(info: GPUTexelCopyTextureInfo, member: string): int32 {
	const index = textureRecords.slotIndex(info.texture.id);
	if (textureRecords.slots[index].swapchainView != 0) { stop(`${member}: the swapchain texture belongs to the platform`); }
	return index;
}

function texelFormatOf(index: int32, member: string, writes: boolean, copy: GPUTexelCopyTextureInfo, size: GPUExtent3D): FormatInfo {
	const info = textures[index].info;
	if (info.depth) {
		checkedDepthTexelCopy(member, textureRecords.slots[index].id, textureRecords.slots[index].format, info.stencil, writes, textureRecords.slots[index].width, textureRecords.slots[index].height, copy.mipLevel, size);
	}
	return info;
}

@noinline function checkedBufferLayout(member: string, blockBytes: int32, slot: int32, info: GPUTexelCopyBufferInfo, size: GPUExtent3D): int32 {
	if (info.offset % 4 != 0) { stop(`${member}.offset ${info.offset} is not a multiple of 4`); }
	return checkedTexelBufferLayout(member, blockBytes, bufferRecords.slots[slot].size, info, size);
}

export function copyBufferToBuffer(source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	const from = bufferRecords.slotIndex(source.id);
	const to = bufferRecords.slotIndex(destination.id);
	wgCopyBufferToBuffer(buffers[from].native, sourceOffset, buffers[to].native, destinationOffset, size);
}

export function copyBufferToTexture(source: GPUTexelCopyBufferInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const to = copyableTexture(destination, "copyBufferToTexture destination");
	const info = texelFormatOf(to, "copyBufferToTexture destination", true, destination, size);
	const bytesPerRow = checkedBufferLayout("copyBufferToTexture source", info.blockBytes, from, source, size);
	wgCopyBufferToTexture(
		buffers[from].native,
		source.offset,
		bytesPerRow,
		source.rowsPerImage == 0 ? size.height : source.rowsPerImage,
		textures[to].native,
		destination.mipLevel,
		destination.origin.x,
		destination.origin.y,
		destination.origin.z,
		size.width,
		size.height,
		size.depthOrArrayLayers,
	);
}

export function copyTextureToBuffer(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyBufferInfo, size: GPUExtent3D): void {
	const from = copyableTexture(source, "copyTextureToBuffer source");
	const to = bufferRecords.slotIndex(destination.buffer.id);
	const info = texelFormatOf(from, "copyTextureToBuffer source", false, source, size);
	const bytesPerRow = checkedBufferLayout("copyTextureToBuffer destination", info.blockBytes, to, destination, size);
	wgCopyTextureToBuffer(
		textures[from].native,
		source.mipLevel,
		source.origin.x,
		source.origin.y,
		source.origin.z,
		buffers[to].native,
		destination.offset,
		bytesPerRow,
		destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage,
		size.width,
		size.height,
		size.depthOrArrayLayers,
	);
}

export function copyTextureToTexture(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const from = copyableTexture(source, "copyTextureToTexture source");
	const to = copyableTexture(destination, "copyTextureToTexture destination");
	wgCopyTextureToTexture(
		textures[from].native,
		source.mipLevel,
		source.origin.x,
		source.origin.y,
		source.origin.z,
		textures[to].native,
		destination.mipLevel,
		destination.origin.x,
		destination.origin.y,
		destination.origin.z,
		size.width,
		size.height,
		size.depthOrArrayLayers,
	);
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	stop("mapAsync is not ported to wgpu: wgpuBufferMapAsync completes in the browser's event loop, and the build has neither ASYNCIFY nor JSPI to block on it");
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	stop("getMappedRange is not ported to wgpu: it needs mapAsync");
}

export function writeMappedRange<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	stop("writeMappedRange is not ported to wgpu: it needs mapAsync");
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = entryPoint(descriptor.compute.entryPoint);
	checkedComputeModule(shaders[s].compute != null, entry, shaders[s].computeEntry);
	const native = wgCreateComputePipeline(
		shaders[s].compute,
		shaders[s].computeEntry,
		shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
		shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
		labelText(descriptor.label),
	);
	if (native == null) { stop(`wgpuDeviceCreateComputePipeline failed for ${labelOf(descriptor.label)}`); }
	const slot: PipelineSlot = { shader: descriptor.compute.module.id, native: native, compute: true };
	put(pipelines, id, slot);
}

export function beginComputePass(encoder: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	const writes = descriptor.timestampWrites;
	if (wgBeginComputePass(
		labelText(descriptor.label),
		timestampNative(writes),
		writes.beginningOfPassWriteIndex,
		writes.endOfPassWriteIndex,
	) == 0) {
		stop("wgpuCommandEncoderBeginComputePass failed");
	}
	computeBound.timestampSet = writes.querySet.id;
	computeBound.timestampEnd = writes.endOfPassWriteIndex;
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	const p = pipelineRecords.slotIndex(pipeline.id);
	wgSetComputePipeline(pipelines[p].native);
}

export function setComputeBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	stageBindGroup(index, bindGroup, dynamicOffsets, true);
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	wgDispatch(x, y, z);
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	const b = slotOf(buffer.id);
	wgDispatchIndirect(buffers[b].native, offset);
}

export function endComputePass(): void {
	wgEndComputePass();
}

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const kind: string = descriptor.type ?? "";
	const timestamp = kind == "timestamp";
	const native = wgCreateQuerySet(timestamp ? 1 : 0, descriptor.count, labelText(descriptor.label));
	if (native == null) { stop(`wgpuDeviceCreateQuerySet failed for ${labelOf(descriptor.label)}`); }
	const slot: QuerySetSlot = {
		native: native,
	};
	put(querySets, id, slot);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	const index = querySetRecords.slotIndex(querySet.id);
	wgReleaseQuerySet(querySets[index].native);
	vacate(querySets, querySet.id);
}

function timestampNative(writes: GPUPassTimestampWrites): Ptr<WgQuerySetImpl> {
	if (writes.querySet.id == 0) { return NO_QUERY_SET; }
	return querySets[querySetRecords.slotIndex(writes.querySet.id)].native;
}

export function resolveQuerySet(querySet: GPUQuerySet, firstQuery: int32, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	const q = querySetRecords.slotIndex(querySet.id);
	const b = bufferRecords.slotIndex(destination.id);
	const bytes = (queryCount as int64) * 8;
	wgResolveQuerySet(querySets[q].native, firstQuery, queryCount, buffers[b].native, destinationOffset);
}

export function beginOcclusionQuery(queryIndex: int32): void {
	wgBeginOcclusionQuery(queryIndex);
}

export function endOcclusionQuery(): void {
	wgEndOcclusionQuery();
}

function limitOf(which: Limit): int32 { return wgLimit(which as int32) as int32; }

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: limitOf(Limit.TextureDimension1D),
		maxTextureDimension2D: limitOf(Limit.TextureDimension2D),
		maxTextureDimension3D: limitOf(Limit.TextureDimension3D),
		maxTextureArrayLayers: limitOf(Limit.TextureArrayLayers),
		maxBindGroups: Math.min(limitOf(Limit.BindGroups), GPU_RESOURCE_GROUP + 1),
		maxSampledTexturesPerShaderStage: Math.min(limitOf(Limit.SampledTextures), GPU_MAX_BIND_GROUP_ENTRIES),
		maxSamplersPerShaderStage: Math.min(limitOf(Limit.Samplers), GPU_MAX_BIND_GROUP_ENTRIES),
		maxStorageBuffersPerShaderStage: Math.min(limitOf(Limit.StorageBuffers), GPU_MAX_BIND_GROUP_ENTRIES),
		maxStorageBuffersInVertexStage: Math.min(limitOf(Limit.StorageBuffers), GPU_MAX_BIND_GROUP_ENTRIES),
		maxStorageTexturesPerShaderStage: Math.min(limitOf(Limit.StorageTextures), GPU_MAX_BIND_GROUP_ENTRIES),
		maxUniformBuffersPerShaderStage: Math.min(limitOf(Limit.UniformBuffers), GPU_MAX_UNIFORM_BLOCKS),
		maxUniformBufferBindingSize: wgLimit(Limit.UniformBindingSize as int32),
		maxStorageBufferBindingSize: wgLimit(Limit.StorageBindingSize as int32),
		maxVertexBuffers: Math.min(limitOf(Limit.VertexBuffers), GPU_MAX_VERTEX_BUFFERS),
		maxVertexAttributes: Math.min(limitOf(Limit.VertexAttributes), GPU_MAX_VERTEX_ATTRIBUTES),
		maxColorAttachments: Math.min(limitOf(Limit.ColorAttachments), GPU_MAX_COLOR_ATTACHMENTS),
		maxComputeWorkgroupSizeX: limitOf(Limit.WorkgroupSizeX),
		maxComputeWorkgroupSizeY: limitOf(Limit.WorkgroupSizeY),
		maxComputeWorkgroupSizeZ: limitOf(Limit.WorkgroupSizeZ),
		maxComputeInvocationsPerWorkgroup: limitOf(Limit.WorkgroupInvocations),
		maxComputeWorkgroupsPerDimension: limitOf(Limit.WorkgroupsPerDimension),
		minUniformBufferOffsetAlignment: limitOf(Limit.UniformAlignment),
		minStorageBufferOffsetAlignment: limitOf(Limit.StorageAlignment),
	};
}

struct FeatureEntry {
	native: WGPUFeatureName;
	name: GPUFeatureName;
}

const FEATURE_TABLE: FeatureEntry[] = [
	{ native: WGPUFeatureName.TimestampQuery, name: "timestamp-query" },
	{ native: WGPUFeatureName.TextureCompressionBC, name: "texture-compression-bc" },
	{ native: WGPUFeatureName.TextureCompressionETC2, name: "texture-compression-etc2" },
	{ native: WGPUFeatureName.TextureCompressionASTC, name: "texture-compression-astc" },
	{ native: WGPUFeatureName.Depth32FloatStencil8, name: "depth32float-stencil8" },
	{ native: WGPUFeatureName.DepthClipControl, name: "depth-clip-control" },
	{ native: WGPUFeatureName.Float32Filterable, name: "float32-filterable" },
	{ native: WGPUFeatureName.Float32Blendable, name: "float32-blendable" },
	{ native: WGPUFeatureName.RG11B10UfloatRenderable, name: "rg11b10ufloat-renderable" },
	{ native: WGPUFeatureName.BGRA8UnormStorage, name: "bgra8unorm-storage" },
	{ native: WGPUFeatureName.IndirectFirstInstance, name: "indirect-first-instance" },
	{ native: WGPUFeatureName.ShaderF16, name: "shader-f16" },
	{ native: WGPUFeatureName.DualSourceBlending, name: "dual-source-blending" },
];

export function features(): GPUSupportedFeatures {
	let bits: uint32 = 0;
	for (const entry of FEATURE_TABLE) {
		if (hasFeature(entry.native)) { bits |= featureBit(entry.name); }
	}
	return { bits: bits };
}

export function pushDebugGroup(label: string): void {
	wgPushDebugGroup(label);
}

export function popDebugGroup(): void {
	wgPopDebugGroup();
}

export function insertDebugMarker(label: string): void {
	wgInsertDebugMarker(label);
}
