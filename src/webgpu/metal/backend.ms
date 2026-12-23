import {
	BindGroupRecord,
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
	sizeInsideMip,
	textureFormatFacts,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_DYNAMIC_OFFSETS,
	GPU_MAX_STAGE_BINDINGS,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_MSL_LENGTHS_SLOT,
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
	GPUColor,
	GPUColorWrite,
	GPUCommandBuffer,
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
	GPUIndexFormat,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUSampler,
	GPUSamplerDescriptor,
	GPUShaderAttribute,
	GPUShaderBinding,
	GPUShaderStage,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUStencilFaceState,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	checkedDepthTexelCopy,
	checkedTexelBufferLayout,
	samplerMaxLod,
	checkedTexelWritePitch,
	featureBit,
	GPU_DRAW_INDEXED_INDIRECT_STRIDE,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	labelText,
	labelOf,
} from "../types.ms";
import {
	cachedCanvas,
	currentFrame,
	replacesWrittenBytes,
	entryOf,
	clampedAnisotropy,
	checkedComputeModule,
	checkedRenderModule,
	computePassOpen,
	occlusionQueryIndex,
	renderPassOpen,
	boundFacts,
	stencilMask,
	colorWriteBits,
	entryBytes,
} from "../validate.ms";
import {
	MtlBufferImpl,
	MtlCommandBufferImpl,
	MtlComputePipelineImpl,
	MtlDepthStateImpl,
	MtlDeviceImpl,
	MtlEncoderImpl,
	MtlFunctionImpl,
	MtlLibraryImpl,
	MtlPipelineImpl,
	MtlQueueImpl,
	MtlSampleBufferImpl,
	MtlSamplerImpl,
	MtlTextureImpl,
	mtlBeginCommandBuffer,
	mtlBeginUploadCommandBuffer,
	mtlBlitBufferToBuffer,
	mtlBlitBufferToTexture,
	mtlBlitTextureToBuffer,
	mtlBlitTextureToTexture,
	mtlComputeMaxThreads,
	mtlComputeSetBuffer,
	mtlComputeSetBytes,
	mtlComputeSetBufferOffset,
	mtlComputeSetPipeline,
	mtlComputeSetSampler,
	mtlComputeSetTexture,
	mtlConstantsDisagreement,
	mtlCopyIn,
	mtlCopyOut,
	mtlComputeBarrier,
	mtlDispatch,
	mtlDispatchIndirect,
	mtlEncoderInsertSignpost,
	mtlEncoderPopDebugGroup,
	mtlEncoderPushDebugGroup,
	mtlForgetSubmitted,
	mtlBeginComputePass,
	mtlMaxBufferLength,
	mtlMaxThreadsPerThreadgroup,
	mtlNewComputePipeline,
	mtlNewMappableBuffer,
	mtlNewSampleBuffer,
	mtlPassSamples,
	mtlPassVisibility,
	mtlPipelineLabel,
	mtlPopDebugGroup,
	mtlPushDebugGroup,
	mtlReleaseComputePipeline,
	mtlReleaseSampleBuffer,
	mtlResolveCounters,
	mtlSetLabel,
	mtlSetVisibility,
	mtlSupportsFloat32Filtering,
	mtlSupportsIndirectBaseInstance,
	mtlSupportsDepthClipControl,
	mtlSupportsAstc,
	mtlSupportsBc,
	mtlSupportsEtc2,
	mtlSupportsPolygonModeLine,
	mtlSupportsRg11b10Render,
	mtlSupportsTimestamps,
	mtlNewStagingBuffer,
	mtlWaitFrame,
	mtlWaitedFrame,
	mtlBeginPass,
	mtlCommit,
	mtlCommitFrame,
	mtlKeepUntilFrameDone,
	mtlPendingReleases,
	mtlReleaseAllPending,
	mtlDeviceFrom,
	mtlDraw,
	mtlDrawIndexed,
	mtlDrawIndexedIndirect,
	mtlEndPass,
	mtlErrorLog,
	mtlFrameSemaphoreCreate,
	mtlFrameSemaphoreWaitAll,
	mtlNewBuffer,
	mtlNewCommandQueue,
	mtlNewDepthState,
	mtlNewFunction,
	mtlNewLibrary,
	mtlNewLibraryFromBytes,
	mtlNewPipeline,
	mtlNewSampler,
	mtlNewTexture,
	mtlNewTextureView,
	mtlPassColor,
	mtlPassDepth,
	mtlPassReset,
	mtlPipelineAttribute,
	mtlPipelineColor,
	mtlPipelineLayout,
	mtlPipelineReset,
	mtlPresentDrawable,
	mtlQueueNative,
	mtlCommandBufferNative,
	mtlReleaseBuffer,
	mtlReleaseDepthState,
	mtlReleaseDevice,
	mtlReleaseFunction,
	mtlReleaseLibrary,
	mtlReleasePipeline,
	mtlReleaseQueue,
	mtlReleaseSampler,
	mtlReleaseTexture,
	mtlSetBlendColor,
	mtlSetFragmentBuffer,
	mtlSetFragmentBytes,
	mtlSetFragmentBufferOffset,
	mtlSetFragmentSampler,
	mtlSetFragmentTexture,
	mtlSetPipeline,
	mtlSetStencilReference,
	mtlSetScissorRect,
	mtlSetVertexBuffer,
	mtlSetVertexBytes,
	mtlSetVertexBufferOffset,
	mtlSetVertexSampler,
	mtlSetVertexTexture,
	mtlSetViewport,
	mtlSupportsSampleCount,
	mtlTakesBytecode,
	mtlTextureFrom,
	mtlTextureNative,
	mtlUsesSharedStorage,
	mtlDeviceName,
	mtlWriteBuffer,
} from "./metal.h";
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
	MTLTextureType,
	MTLVertexFormat,
	MTLWinding,
} from "./constants";

@compile("./metal.m");
@passL("-framework Metal");
@passL("-framework QuartzCore");
@passL("-framework Foundation");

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

const FRAMES_IN_FLIGHT = 2;
const UNIFORM_OFFSET_ALIGNMENT = 256;
const MAX_STAGE_UNIFORM_BUFFERS = 8;
const MAX_STAGE_TEXTURES = 32;
const MAX_STAGE_SAMPLERS = 16;
const MAX_STAGE_BUFFERS = 31;
const MAX_DISPATCH_GROUPS = 65535;
const STORAGE_OFFSET_ALIGNMENT = 32;
const QUERY_BYTES = 8;
const VERTEX_BUFFER_BASE = 23;
const STAGE_VERTEX = 0;
const STAGE_FRAGMENT = 1;
const STAGE_COMPUTE = 2;
const STAGE_COUNT = 3;

const MAX_TEXTURE_DIMENSION_2D = 16384;
const MAX_TEXTURE_DIMENSION_3D = 2048;
const MAX_TEXTURE_ARRAY_LAYERS = 2048;
const NO_SAMPLER = null as unknown as Ptr<MtlSamplerImpl>;
const NO_BUFFER = null as unknown as Ptr<MtlBufferImpl>;
const NO_TEXTURE = null as unknown as Ptr<MtlTextureImpl>;
const NO_COMMAND_BUFFER = null as unknown as Ptr<MtlCommandBufferImpl>;
const NO_ENCODER = null as unknown as Ptr<MtlEncoderImpl>;
const NO_SAMPLE_BUFFER = null as unknown as Ptr<MtlSampleBufferImpl>;

struct FormatInfo {
	pixel: MTLPixelFormat;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

struct BufferSlot {
	natives: Ptr<MtlBufferImpl>[2];
	active: int32;
	inPlace: boolean;
	gpuUseFrame: int64;
	cpuWriteFrame: int64;
	turns: DispatchTurns;
}

struct TextureSlot {
	native: Ptr<MtlTextureImpl>;
	gpuUseFrame: int64;
	turns: DispatchTurns;
}

// The last dispatches that read and wrote a resource, numbered from 1.
struct DispatchTurns {
	read: int64;
	wrote: int64;
}

struct ViewSlot {
	viewType: MTLTextureType;
	direct: boolean;
	native: Ptr<MtlTextureImpl>;
	swapchainTexture: Ptr<MtlTextureImpl>;
	swapchainResolve: Ptr<MtlTextureImpl>;
}

struct SamplerSlot {
	native: Ptr<MtlSamplerImpl>;
}

struct NativeBinding {
	binding: int32;
	kind: BindingKind;
	vertexStage: boolean;
	fragmentStage: boolean;
	computeStage: boolean;
	writable: boolean;
	nativeSlot: int32;
	size: int32;
	storageFormat: GPUTextureFormat | null;
}

struct ShaderSlot {
	vertexLibrary: Ptr<MtlLibraryImpl>;
	fragmentLibrary: Ptr<MtlLibraryImpl>;
	vertex: Ptr<MtlFunctionImpl>;
	fragment: Ptr<MtlFunctionImpl>;
	computeLibrary: Ptr<MtlLibraryImpl>;
	compute: Ptr<MtlFunctionImpl>;
	computeEntry: string;
	workgroup: int32[3];
	uniforms: NativeBinding[GPU_MAX_SHADER_BINDINGS];
	uniformCount: int32;
	resources: NativeBinding[GPU_MAX_SHADER_BINDINGS];
	resourceCount: int32;
	attributes: GPUShaderAttribute[16];
}

struct PipelineSlot {
	shader: uint32;
	state: Ptr<MtlPipelineImpl>;
	computeState: Ptr<MtlComputePipelineImpl>;
	compute: boolean;
	depth: Ptr<MtlDepthStateImpl>;
	cullMode: MTLCullMode;
	winding: MTLWinding;
	depthBias: float32;
	depthBiasSlope: float32;
	depthBiasClamp: float32;
	depthClamp: int32;
	wireframe: int32;
	primitive: MTLPrimitiveType;
	strides: int32[2];
}

struct ResolvedBinding {
	binding: int32;
	kind: BindingKind;
	vertexStage: boolean;
	fragmentStage: boolean;
	nativeSlot: int32;
	entry: int32;
	dynamicIndex: int32;
	offset: int64;
	id: uint32;
}

struct BindGroupSlot {
	group: int32;
	entries: GPUBindGroupEntry[GPU_MAX_BIND_GROUP_ENTRIES];
	entryCount: int32;
	resolved: ResolvedBinding[GPU_MAX_SHADER_BINDINGS];
	resolvedCount: int32;
}

export struct BindStats {
	buffers: int64;
	offsets: int64;
	textures: int64;
	samplers: int64;
}

struct QuerySetSlot {
	samples: Ptr<MtlSampleBufferImpl>;
	visibility: Ptr<MtlBufferImpl>;
}

struct BoundState {
	appliedPipeline: uint32;
	indexType: MTLIndexType;
	indexBytes: int64;
	vertexDirty: boolean;
	resourcesDirty: boolean;
	uniformsDirty: boolean;
	vertexIds: uint32[GPU_MAX_VERTEX_BUFFERS];
	vertexOffsets: int64[GPU_MAX_VERTEX_BUFFERS];
	groupIds: uint32[2];
	dynamicOffsets: uint32[GPU_MAX_DYNAMIC_OFFSETS];
}

let device: Ptr<MtlDeviceImpl> = null as unknown as Ptr<MtlDeviceImpl>;
let queue: Ptr<MtlQueueImpl> = null as unknown as Ptr<MtlQueueImpl>;
let sharedStorage = true;
let commandBuffer: Ptr<MtlCommandBufferImpl> = NO_COMMAND_BUFFER;
let uploads: Ptr<MtlCommandBufferImpl> = NO_COMMAND_BUFFER;
let encoder: Ptr<MtlEncoderImpl> = NO_ENCODER;
let passShowsScreen = false;
let computeStale = false;
let computeEncoder: Ptr<MtlEncoderImpl> = NO_ENCODER;
// The next dispatch's number, and the last one everything after it waits for.
let dispatchTurn: int64 = 1;
let settledTurn: int64 = 0;
let bound: BoundState = { appliedPipeline: 0 };
let boundBuffers: Vec<Ptr<MtlBufferImpl>> = [];
let boundOffsets: Vec<int64> = [];
let boundTextures: Vec<Ptr<MtlTextureImpl>> = [];
let boundSamplers: Vec<Ptr<MtlSamplerImpl>> = [];
// Per stage, the bytes of the storage binding at each buffer slot below GPU_MSL_LENGTHS_SLOT.
let bufferLengths: Vec<uint32> = [];
let stats: BindStats = { buffers: 0 };
let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export const BACKEND = "metal";

export function beginUse(): void {}
export function endUse(): void {}

let buffers: Vec<BufferSlot> = [{}];
let textures: Vec<TextureSlot> = [{}];
let views: Vec<ViewSlot> = [{}];
let samplers: Vec<SamplerSlot> = [{}];
let shaders: Vec<ShaderSlot> = [{}];
let pipelines: Vec<PipelineSlot> = [{}];
let bindGroups: Vec<BindGroupSlot> = [{}];
let querySets: Vec<QuerySetSlot> = [{}];

function stop(message: string): never {
	console.log(`webgpu metal: ${message}`);
	unreachable;
}

function stopOnMember(member: string, value: string): never {
	console.log(`webgpu metal: ${member} '${value}' is not supported`);
	unreachable;
}

@inline function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }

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

function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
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

function compareFunction(compare: string | null, member: string): MTLCompareFunction {
	return compareNative(COMPARE_FUNCTIONS, compare, member, "metal");
}

function cullMode(cull: string): MTLCullMode {
	return match (cull) {
		"none" => MTLCullMode.None,
		"front" => MTLCullMode.Front,
		"back" => MTLCullMode.Back,
		_ => stopOnMember("primitive.cullMode", cull),
	};
}

function winding(face: string): MTLWinding {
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

function blendFactor(factor: string | null, member: string): MTLBlendFactor {
	return blendFactorNative(BLEND_FACTORS, factor, member, "metal");
}

function destinationFactor(factor: string | null, member: string): MTLBlendFactor {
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

function blendOperation(operation: string, member: string): MTLBlendOperation {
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

function stencilOperation(operation: string, member: string): MTLStencilOperation {
	return stencilOperationNative(STENCIL_OPERATIONS, operation, member, "metal");
}

function colorWriteMask(mask: int32 | null): int32 {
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

function vertexFormat(format: string): MTLVertexFormat {
	return vertexFormatNative(VERTEX_FORMATS, format, "vertex attribute format", "metal");
}

const ADDRESS_MODES: MTLSamplerAddressMode[] = [
	MTLSamplerAddressMode.ClampToEdge,
	MTLSamplerAddressMode.Repeat,
	MTLSamplerAddressMode.MirrorRepeat,
];

function addressMode(mode: string, member: string): MTLSamplerAddressMode {
	return addressModeNative(ADDRESS_MODES, mode, member, "metal");
}

function filterMode(filter: string, member: string): MTLSamplerMinMagFilter {
	return match (filter) {
		"" | "nearest" => MTLSamplerMinMagFilter.Nearest,
		"linear" => MTLSamplerMinMagFilter.Linear,
		_ => stopOnMember(member, filter),
	};
}

function mipFilterMode(filter: string, member: string): MTLSamplerMipFilter {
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

function primitiveType(topology: string | null): MTLPrimitiveType {
	return topologyNative(PRIMITIVE_TYPES, topology, "primitive.topology", "metal");
}

function indexType(format: GPUIndexFormat): MTLIndexType {
	const value: string = format;
	return match (value) {
		"uint16" => MTLIndexType.UInt16,
		"uint32" => MTLIndexType.UInt32,
		_ => stopOnMember("setIndexBuffer indexFormat", value),
	};
}

// In the order of metal.m's driverConstants.
const CHECKED_PIXEL_FORMATS: GPUTextureFormat[] = [
	"r8unorm", "rg8unorm", "rgba8unorm", "rgba8unorm-srgb", "bgra8unorm", "bgra8unorm-srgb",
	"rgba8uint", "rgba8sint", "r16float", "rg16float", "rgba16float", "rgba16uint", "r32float",
	"rg32float", "rgba32float", "rgba32uint", "r32uint", "rgb10a2unorm", "rg11b10ufloat",
	"depth16unorm", "depth32float", "depth24plus-stencil8", "bc1-rgba-unorm", "bc3-rgba-unorm",
	"bc4-r-unorm", "bc5-rg-unorm", "bc7-rgba-unorm", "etc2-rgb8unorm", "etc2-rgba8unorm",
	"eac-r11unorm", "eac-rg11unorm", "astc-4x4-unorm",
];
const CHECKED_VERTEX_FORMATS: string[] = [
	"uint8x2", "uint8x4", "sint8x2", "sint8x4", "unorm8x2", "unorm8x4", "snorm8x2", "snorm8x4",
	"uint16x2", "uint16x4", "sint16x2", "sint16x4", "unorm16x2", "unorm16x4", "snorm16x2",
	"snorm16x4", "float16x2", "float16x4", "float32", "float32x2", "float32x3", "float32x4",
	"sint32", "sint32x2", "sint32x3", "sint32x4", "uint32", "uint32x2", "uint32x3", "uint32x4",
];
const CHECKED_BLEND_FACTORS: string[] = [
	"zero", "one", "src", "one-minus-src", "src-alpha", "one-minus-src-alpha", "dst",
	"one-minus-dst", "dst-alpha", "one-minus-dst-alpha", "src-alpha-saturated", "constant",
	"one-minus-constant",
];
const CHECKED_BLEND_OPERATIONS: string[] = [
	"add", "subtract", "reverse-subtract", "min", "max",
];
const CHECKED_STENCIL_OPERATIONS: string[] = [
	"keep", "zero", "replace", "increment-clamp", "decrement-clamp", "invert", "increment-wrap",
	"decrement-wrap",
];
const CHECKED_COMPARE_FUNCTIONS: string[] = [
	"never", "less", "equal", "less-equal", "greater", "not-equal", "greater-equal", "always",
];
const CHECKED_TOPOLOGIES: string[] = [
	"point-list", "line-list", "line-strip", "triangle-list", "triangle-strip",
];

function checkMirroredConstants(): void {
	let values: Vec<int32> = [MTLPixelFormat.Invalid as int32];
	for (const format of CHECKED_PIXEL_FORMATS) { values.push(formatInfo(format, "x").pixel as int32); }
	for (const format of CHECKED_VERTEX_FORMATS) { values.push(vertexFormat(format) as int32); }
	for (const factor of CHECKED_BLEND_FACTORS) { values.push(blendFactor(factor, "x") as int32); }
	for (const operation of CHECKED_BLEND_OPERATIONS) { values.push(blendOperation(operation, "x") as int32); }
	for (const operation of CHECKED_STENCIL_OPERATIONS) { values.push(stencilOperation(operation, "x") as int32); }
	values.push(MTLCompareFunction.Never as int32);
	for (const compare of CHECKED_COMPARE_FUNCTIONS) { values.push(compareFunction(compare, "x") as int32); }
	values.push(cullMode("none") as int32);
	values.push(cullMode("front") as int32);
	values.push(cullMode("back") as int32);
	values.push(winding("cw") as int32);
	values.push(winding("ccw") as int32);
	values.push(MTLColorWriteMask.Red as int32);
	values.push(MTLColorWriteMask.Green as int32);
	values.push(MTLColorWriteMask.Blue as int32);
	values.push(MTLColorWriteMask.Alpha as int32);
	values.push(filterMode("nearest", "x") as int32);
	values.push(filterMode("linear", "x") as int32);
	values.push(mipFilterMode("nearest", "x") as int32);
	values.push(mipFilterMode("linear", "x") as int32);
	values.push(addressMode("clamp-to-edge", "x") as int32);
	values.push(addressMode("repeat", "x") as int32);
	values.push(addressMode("mirror-repeat", "x") as int32);
	for (const topology of CHECKED_TOPOLOGIES) { values.push(primitiveType(topology) as int32); }
	values.push(indexType("uint16") as int32);
	values.push(indexType("uint32") as int32);
	values.push(MTLTextureType.TwoD as int32);
	values.push(MTLTextureType.TwoDArray as int32);
	values.push(MTLTextureType.TwoDMultisample as int32);
	values.push(MTLTextureType.Cube as int32);
	values.push(MTLTextureType.CubeArray as int32);
	values.push(MTLTextureType.ThreeD as int32);
	values.push(MTLLoadAction.Load as int32);
	values.push(MTLLoadAction.Clear as int32);
	values.push(MTLStoreAction.DontCare as int32);
	values.push(MTLStoreAction.Store as int32);
	values.push(MTLStoreAction.MultisampleResolve as int32);
	values.push(MTLStoreAction.StoreAndMultisampleResolve as int32);
	const disagreement: string = mtlConstantsDisagreement(values[0], values.length as int32) as string;
	if (disagreement != "") { stop(`a constant of constants.ms disagrees with metal.m, ${disagreement}`); }
}

export function bindStats(): BindStats { return stats; }

export function pendingReleases(): int64 { return mtlPendingReleases(); }

export function mapWaitedFrame(): int64 { return mtlWaitedFrame(); }

let deviceName: string = "";

function holdDevice(native: Ptr<void>): void {
	device = mtlDeviceFrom(native);
	queue = mtlNewCommandQueue(device);
	sharedStorage = mtlUsesSharedStorage(device) == 1;
}

function releaseDevice(): void {
	mtlReleaseQueue(queue);
	mtlReleaseDevice(device);
}

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device === null) { stop("requestDevice needs the native MTLDevice"); }
	checkMirroredConstants();
	holdDevice(environment.device);
	deviceName = mtlDeviceName(device) as string;
	mtlFrameSemaphoreCreate(FRAMES_IN_FLIGHT);
	dropCommands();
	resetBound();
	const sampleCount = cachedCanvas().sampleCount;
	if (mtlSupportsSampleCount(device, sampleCount) == 0) {
		stopOnMember("NativeEnvironment.sampleCount", `${sampleCount}`);
	}
	return { id: 1, queue: { id: 1 } };
}

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	adoptSwapchainTexture(color, "NativeEnvironment.colorFormat");
	if (depth != 0) { adoptSwapchainTexture(depth, "NativeEnvironment.depthFormat"); }
}

function adoptSwapchainTexture(id: uint32, member: string): void {
	formatInfo(textureRecords.record(id).format, member);
	put(textures, id, textures[0]);
	put(views, textureRecords.record(id).swapchainView, views[0]);
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	formatInfo(format, "formatRenderable format");
	return true;
}

export function shutdown(): void {
	deviceName = "";
	commitFrame();
	mtlFrameSemaphoreWaitAll();
	mtlForgetSubmitted();
	mtlReleaseAllPending();
	releaseDevice();
}

export function adapterInfo(): GPUAdapterInfo {
	return { backend: "metal", originTopLeft: true, depthZeroToOne: true, device: deviceName, isFallbackAdapter: false };
}

export function nativeTexture(texture: GPUTexture): Ptr<void> {
	return mtlTextureNative(liveTexture(textureRecords.slotIndex(texture.id)));
}

export function nativeQueue(): Ptr<void> { return mtlQueueNative(queue); }

export function nativeCommandBuffer(): Ptr<void> { return mtlCommandBufferNative(commandBuffer); }

// A CPU write waits for the oldest frame in flight as a pass does (sokol _sg_mtl_begin_pass):
// it lands in a copy the frame before last may still read.
function beginFrame(): void {
	if (commandBuffer != null) { return; }
	commandBuffer = mtlBeginCommandBuffer(queue);
}

function openUploads(): void {
	if (uploads == null) { uploads = mtlBeginUploadCommandBuffer(queue); }
}

function openRenderEncoder(label: string | null): void {
	encoder = mtlBeginPass(commandBuffer);
	if (encoder == null) { stop("renderCommandEncoderWithDescriptor returned nil"); }
	mtlSetLabel(encoder as Ptr<void>, labelText(label));
}

function closeRenderEncoder(): void {
	mtlEndPass(encoder);
	encoder = NO_ENCODER;
}

function openComputeEncoder(label: string | null): void {
	computeEncoder = mtlBeginComputePass(commandBuffer, labelText(label));
	if (computeEncoder == null) { stop("computeCommandEncoder returned nil"); }
}

function closeComputeEncoder(): void {
	mtlEndPass(computeEncoder);
	computeEncoder = NO_ENCODER;
}

function dropCommands(): void {
	commandBuffer = NO_COMMAND_BUFFER;
	uploads = NO_COMMAND_BUFFER;
	encoder = NO_ENCODER;
	computeEncoder = NO_ENCODER;
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	const usage = descriptor.usage;
	const mapWrite = has(usage, GPUBufferUsage.MAP_WRITE as int32);
	const mapped = mapWrite || has(usage, GPUBufferUsage.MAP_READ as int32);
	const native = mapped
		? mtlNewMappableBuffer(device, descriptor.size, mapWrite ? 1 : 0)
		: mtlNewBuffer(device, descriptor.size, sharedStorage ? 1 : 0);
	if (native == null) { stop(`newBufferWithLength failed for ${labelOf(descriptor.label)}`); }
	mtlSetLabel(native as Ptr<void>, labelText(descriptor.label));
	const slot: BufferSlot = {
		natives: [native, NO_BUFFER],
		active: 0,
		inPlace: mapped || has(usage, GPUBufferUsage.STORAGE as int32) || has(usage, GPUBufferUsage.QUERY_RESOLVE as int32),
		gpuUseFrame: -1,
		cpuWriteFrame: -1,
	};
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	const index = bufferRecords.slotIndex(buffer.id);
	for (let s = 0; s < FRAMES_IN_FLIGHT; s++) {
		if (buffers[index].natives[s] != null) { mtlReleaseBuffer(buffers[index].natives[s]); }
	}
	vacate(buffers, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const bytes = (data.length as int64) * (sizeof T as int64);
	const index = bufferRecords.slotIndex(buffer.id);
	if (buffers[index].inPlace) {
		writeBufferInPlace(index, offset, data, bytes);
		return;
	}
	const record = bufferRecords.slots[index];
	if (!record.transient && buffers[index].cpuWriteFrame != currentFrame() && !replacesWrittenBytes(index, offset, bytes)) {
		uploadBuffer(index, offset, data, bytes);
		return;
	}
	beginFrame();
	if (record.writtenFrame >= 0 && record.writtenFrame != currentFrame()) { nextBufferCopy(index); }
	buffers[index].cpuWriteFrame = currentFrame();
	const native = buffers[index].natives[buffers[index].active];
	mtlWriteBuffer(native, offset, data[0], bytes, sharedStorage ? 0 : 1);
}

// Committed ahead of the frame's command buffer, so the write lands before every command of the
// frame, as WebGPU orders queue.writeBuffer before the submit that follows it.
function uploadBuffer<T>(index: int32, offset: int64, data: Readonly<Span<T>>, bytes: int64): void {
	openUploads();
	const staging = mtlNewStagingBuffer(device, data[0], 0, bytes);
	if (staging == null) { stop(`newBufferWithBytes failed for the write to GPUBuffer ${bufferRecords.slots[index].id}`); }
	mtlBlitBufferToBuffer(uploads, staging, 0, buffers[index].natives[buffers[index].active], offset, bytes);
	mtlReleaseBuffer(staging);
}

// A buffer a GPU copy writes, or a mappable one, keeps one live copy, so a CPU write joins the
// frame's command buffer behind the earlier copies instead of landing before them.
function writeBufferInPlace<T>(index: int32, offset: int64, data: Readonly<Span<T>>, bytes: int64): void {
	if (renderPassOpen() || computePassOpen()) { stop(`writeBuffer on GPUBuffer ${bufferRecords.slots[index].id} inside a pass: its copies are GPU commands`); }
	beginFrame();
	const staging = mtlNewStagingBuffer(device, data[0], 0, bytes);
	if (staging == null) { stop(`newBufferWithBytes failed for the write to GPUBuffer ${bufferRecords.slots[index].id}`); }
	mtlBlitBufferToBuffer(commandBuffer, staging, 0, buffers[index].natives[buffers[index].active], offset, bytes);
	mtlReleaseBuffer(staging);
	buffers[index].gpuUseFrame = currentFrame();
}

function nextBufferCopy(index: int32): void {
	const next = 1 - buffers[index].active;
	if (buffers[index].natives[next] == null) {
		buffers[index].natives[next] = mtlNewBuffer(device, bufferRecords.slots[index].size, sharedStorage ? 1 : 0);
		if (buffers[index].natives[next] == null) { stop(`newBufferWithLength failed for GPUBuffer ${bufferRecords.slots[index].id}`); }
	}
	buffers[index].active = next;
	invalidateBindings();
}

function resetBound(): void { bound = { appliedPipeline: 0 }; }

function invalidateBindings(): void {
	bound.vertexDirty = true;
	bound.resourcesDirty = true;
	bound.uniformsDirty = true;
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") { stopOnMember("GPUTextureDescriptor.dimension", dimension); }
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && mtlSupportsSampleCount(device, sampleCount) == 0) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`);
	}
	const attachment = has(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	const storage = has(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32);
	if (storage && (sampleCount != 1 || info.depth)) { stop("GPUTextureUsage.STORAGE_BINDING takes a single-sample colour texture"); }
	const native = newTexture(texture.width, texture.height, texture.layers, texture.mipLevels, texture.volume, info.pixel, sampleCount, attachment, storage);
	if (native == null) { stop(`newTextureWithDescriptor failed for ${labelOf(descriptor.label)}`); }
	mtlSetLabel(native as Ptr<void>, labelText(descriptor.label));
	put(textures, texture.id, { native: native, gpuUseFrame: -1 });
}

function naturalType(volume: boolean, layers: int32, sampleCount: int32): MTLTextureType {
	if (volume) { return MTLTextureType.ThreeD; }
	if (sampleCount > 1) { return MTLTextureType.TwoDMultisample; }
	return layers > 1 ? MTLTextureType.TwoDArray : MTLTextureType.TwoD;
}

function newTexture(
	width: int32,
	height: int32,
	layers: int32,
	mipLevels: int32,
	volume: boolean,
	pixel: MTLPixelFormat,
	sampleCount: int32,
	attachment: boolean,
	storage: boolean,
): Ptr<MtlTextureImpl> {
	return mtlNewTexture(
		device,
		width,
		height,
		layers,
		mipLevels,
		naturalType(volume, layers, sampleCount) as int32,
		pixel as int32,
		sampleCount,
		attachment ? 1 : 0,
		storage ? 1 : 0,
	);
}

export function destroyTexture(texture: GPUTexture): void {
	mtlReleaseTexture(textures[textureRecords.slotIndex(texture.id)].native);
	vacate(textures, texture.id);
}

// A sampled texture is Private as wgpu-hal makes every texture (metal/device.rs:559-572 at 4fb3cca),
// so every write is a staging buffer and a blit. It goes to the upload command buffer, committed
// ahead of the frame's, as wgpu-core encodes it into pending writes (device/queue.rs:1051-1214),
// unless a command of this frame already uses the texture: then the blit joins the frame's command
// buffer behind that use, which no blit can do inside a pass.
export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const bytes = (data.length as int64) * (sizeof T as int64);
	const rowPitch = textureCopyPitch(index, bytes, destination, layout, size);
	const imageBytes = (rowPitch as int64) * (layout.rowsPerImage as int64);
	const info = formatInfo(textureRecords.slots[index].format, "texture format");
	const rows = size.height / info.blockSide;
	const rowBytes = size.width / info.blockSide * info.blockBytes;
	const span = imageBytes * ((size.depthOrArrayLayers - 1) as int64) + (rowPitch as int64) * ((rows - 1) as int64) + (rowBytes as int64);
	const inside = sizeInsideMip(size, textureRecords.slots[index].width, textureRecords.slots[index].height, destination);
	let target = uploads;
	if (textures[index].gpuUseFrame == currentFrame()) {
		if (renderPassOpen() || computePassOpen()) {
			stop(`writeTexture of ${size.width}x${size.height} on GPUTexture ${textureRecords.slots[index].id} inside a pass: a command of this frame already uses it, and a blit cannot join the frame inside a pass`);
		}
		beginFrame();
		target = commandBuffer;
	} else {
		openUploads();
		target = uploads;
	}
	const staging = mtlNewStagingBuffer(device, data[0], layout.offset, span);
	if (staging == null) { stop(`newBufferWithBytes failed for the write to GPUTexture ${textureRecords.slots[index].id}`); }
	const native = textures[index].native;
	if (textureRecords.slots[index].volume) {
		mtlBlitBufferToTexture(target, staging, 0, rowPitch, imageBytes as int32, inside.width, inside.height, size.depthOrArrayLayers, native, 0, destination.mipLevel, destination.origin.x, destination.origin.y, destination.origin.z);
	} else {
		for (let i = 0; i < size.depthOrArrayLayers; i++) {
			mtlBlitBufferToTexture(target, staging, imageBytes * (i as int64), rowPitch, 0, inside.width, inside.height, 1, native, destination.origin.z + i, destination.mipLevel, destination.origin.x, destination.origin.y, 0);
		}
	}
	mtlReleaseBuffer(staging);
}

function textureCopyPitch(
	index: int32,
	bytes: int64,
	destination: GPUTexelCopyTextureInfo,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): int32 {
	const width = textureRecords.slots[index].width;
	const height = textureRecords.slots[index].height;
	if (!has(textureRecords.slots[index].usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${textureRecords.slots[index].id}, created without COPY_DST`);
	}
	if (textureRecords.slots[index].sampleCount != 1) { stop(`writeTexture on GPUTexture ${textureRecords.slots[index].id}, which is multisampled`); }
	const volume = textureRecords.slots[index].volume;
	const mip = destination.mipLevel;
	const mips = textureRecords.slots[index].mipLevels;
	const depth = volume && mip >= 0 && mip < mips ? Math.max(1, textureRecords.slots[index].layers >> mip) : textureRecords.slots[index].layers;
	const info = formatInfo(textureRecords.slots[index].format, "texture format");
	return checkedTexelWritePitch(
		width,
		height,
		mips,
		depth,
		info.blockBytes,
		info.blockSide,
		bytes,
		destination,
		layout,
		size,
	);
}

function viewTypeOf(name: string, t: int32): MTLTextureType {
	return match (name) {
		"2d" => textureRecords.slots[t].sampleCount > 1 ? MTLTextureType.TwoDMultisample : MTLTextureType.TwoD,
		"2d-array" => MTLTextureType.TwoDArray,
		"cube" => MTLTextureType.Cube,
		"cube-array" => MTLTextureType.CubeArray,
		"3d" => MTLTextureType.ThreeD,
		_ => stopOnMember("GPUTextureViewDescriptor.dimension", name),
	};
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	const t = textureRecords.slotIndex(view.texture);
	const texture = textureRecords.slots[t];
	const viewType = viewTypeOf(view.dimension, t);
	const direct = viewType == naturalType(texture.volume, texture.layers, texture.sampleCount)
		&& view.baseMip == 0 && view.mipCount == texture.mipLevels && view.baseLayer == 0 && (texture.volume || view.layerCount == texture.layers);
	put(views, view.id, { viewType: viewType, direct: direct, native: NO_TEXTURE, swapchainTexture: NO_TEXTURE, swapchainResolve: NO_TEXTURE });
}

export function destroyView(view: GPUTextureView): void {
	const index = viewRecords.slotIndex(view.id);
	if (views[index].native != null) { mtlReleaseTexture(views[index].native); }
	vacate(views, view.id);
}

function attachmentNative(v: int32): Ptr<MtlTextureImpl> {
	if (viewRecords.slots[v].swapchain) { return views[v].swapchainTexture; }
	return liveTexture(textureRecords.slotIndex(viewRecords.slots[v].texture));
}

function viewNative(v: int32): Ptr<MtlTextureImpl> {
	const base = attachmentNative(v);
	if (viewRecords.slots[v].swapchain || views[v].direct) { return base; }
	const t = textureRecords.slotIndex(viewRecords.slots[v].texture);
	if (views[v].native == null) {
		const layerCount = views[v].viewType == MTLTextureType.ThreeD ? 1 : viewRecords.slots[v].layerCount;
		views[v].native = mtlNewTextureView(
			base,
			formatInfo(textureRecords.slots[t].format, "texture format").pixel as int32,
			views[v].viewType as int32,
			viewRecords.slots[v].baseMip,
			viewRecords.slots[v].mipCount,
			viewRecords.slots[v].baseLayer,
			layerCount,
		);
		if (views[v].native == null) { stop(`newTextureViewWithPixelFormat failed for GPUTexture ${textureRecords.slots[t].id}`); }
	}
	return views[v].native;
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.renderView === null) { stop("the native swapchain has no render view"); }
	const v = viewRecords.slotIndex(textureRecords.slots[textureRecords.slotIndex(swapchainColor)].swapchainView);
	views[v].swapchainTexture = mtlTextureFrom(swapchain.renderView);
	views[v].swapchainResolve = swapchain.resolveView === null ? NO_TEXTURE : mtlTextureFrom(swapchain.resolveView);
	mtlKeepUntilFrameDone(views[v].swapchainTexture);
	mtlKeepUntilFrameDone(views[v].swapchainResolve);
	textures[textureRecords.slotIndex(swapchainColor)].native = swapchain.sampleCount > 1 ? views[v].swapchainResolve : views[v].swapchainTexture;
	if (swapchainDepth != 0) {
		if (swapchain.depthStencilView === null) { stop("the canvas has a depth format and the native swapchain no depth view"); }
		const d = viewRecords.slotIndex(textureRecords.slots[textureRecords.slotIndex(swapchainDepth)].swapchainView);
		views[d].swapchainTexture = mtlTextureFrom(swapchain.depthStencilView);
		mtlKeepUntilFrameDone(views[d].swapchainTexture);
	}
}

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	const minFilter = filterMode(descriptor.minFilter ?? "", "GPUSamplerDescriptor.minFilter");
	const magFilter = filterMode(descriptor.magFilter ?? "", "GPUSamplerDescriptor.magFilter");
	const mipFilter = mipFilterMode(descriptor.mipmapFilter ?? "", "GPUSamplerDescriptor.mipmapFilter");
	const maxAnisotropy = clampedAnisotropy(descriptor.maxAnisotropy);
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	const compare = descriptor.compare;
	const native = mtlNewSampler(
		device,
		minFilter as int32,
		magFilter as int32,
		mipFilter as int32,
		addressMode(descriptor.addressModeU ?? "", "GPUSamplerDescriptor.addressModeU") as int32,
		addressMode(descriptor.addressModeV ?? "", "GPUSamplerDescriptor.addressModeV") as int32,
		addressMode(descriptor.addressModeW ?? "", "GPUSamplerDescriptor.addressModeW") as int32,
		descriptor.lodMinClamp,
		maxLod,
		maxAnisotropy,
		(compare == null ? MTLCompareFunction.Never : compareFunction(compare, "GPUSamplerDescriptor.compare")) as int32,
		labelText(descriptor.label),
	);
	if (native == null) { stop(`newSamplerStateWithDescriptor failed for ${labelOf(descriptor.label)}`); }
	put(samplers, id, { native: native });
}

export function destroySampler(sampler: GPUSampler): void {
	const index = samplerRecords.slotIndex(sampler.id);
	mtlReleaseSampler(samplers[index].native);
	vacate(samplers, sampler.id);
}

function compileLibrary(code: string, bytecode: Readonly<Vec<uint8>>, stage: string, label: string | null, strictMath: boolean): Ptr<MtlLibraryImpl> {
	if (bytecode.length > 0 && mtlTakesBytecode() != 0) {
		if (strictMath) {
			stop(`${labelOf(label)} asks for strictMath with precompiled ${stage} bytecode, which was built relaxed; give it MSL`);
		}
		const loaded = mtlNewLibraryFromBytes(device, bytecode[0], bytecode.length as int64);
		if (loaded == null) {
			const log: string = mtlErrorLog() as string;
			stop(`the device rejected GPUShaderModuleDescriptor.${stage}Bytecode of ${labelOf(label)}:\n${log}`);
		}
		return loaded;
	}
	if (code == "") {
		stop(`the ${stage} of ${labelOf(label)} has no MSL and no bytecode this device takes`);
	}
	const library = mtlNewLibrary(device, code, strictMath ? 1 : 0);
	if (library == null) {
		const log: string = mtlErrorLog() as string;
		stop(`the ${stage} MSL of ${labelOf(label)} does not compile:\n${log}`);
	}
	return library;
}

function entryFunction(library: Ptr<MtlLibraryImpl>, entryPoint: string, stage: string, label: string | null): Ptr<MtlFunctionImpl> {
	const entry = entryPoint == "" ? "_main" : entryPoint;
	const found = mtlNewFunction(library, entry);
	if (found == null) { stop(`the ${stage} MSL of ${labelOf(label)} has no function '${entry}'`); }
	return found;
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	const compute = descriptor.computeCode != "" || descriptor.computeBytecode.length > 0;
	let slot: ShaderSlot = {};
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName == null) { continue; }
		const visibility = descriptor.bindings[i].visibility;
		const native: NativeBinding = {
			binding: descriptor.bindings[i].binding,
			kind: bindingKind(kindName, "metal"),
			vertexStage: (visibility & (GPUShaderStage.VERTEX as int32)) != 0,
			fragmentStage: (visibility & (GPUShaderStage.FRAGMENT as int32)) != 0,
			computeStage: compute,
			writable: bindingWritable(descriptor.bindings[i]),
			nativeSlot: descriptor.bindings[i].nativeSlot,
			size: descriptor.bindings[i].size,
			storageFormat: descriptor.bindings[i].storageFormat,
		};
		checkBinding(native);
		if (native.kind == BindingKind.Uniform) {
			slot.uniforms[slot.uniformCount] = native;
			slot.uniformCount += 1;
		} else {
			slot.resources[slot.resourceCount] = native;
			slot.resourceCount += 1;
		}
	}
	slot.attributes = descriptor.attributes;
	if (compute) {
		const size: int32[3] = descriptor.workgroupSize;
		if (size[0] <= 0 || size[1] <= 0 || size[2] <= 0) {
			stop("a compute GPUShaderModule needs workgroupSize: Metal takes the threadgroup size at dispatch");
		}
		slot.workgroup = size;
		slot.computeEntry = descriptor.computeEntryPoint == "" ? "_main" : descriptor.computeEntryPoint;
		slot.computeLibrary = compileLibrary(descriptor.computeCode, descriptor.computeBytecode, "compute", descriptor.label, descriptor.strictMath);
		slot.compute = entryFunction(slot.computeLibrary, slot.computeEntry, "compute", descriptor.label);
	} else {
		slot.vertexLibrary = compileLibrary(descriptor.vertexCode, descriptor.vertexBytecode, "vertex", descriptor.label, descriptor.strictMath);
		slot.fragmentLibrary = compileLibrary(descriptor.fragmentCode, descriptor.fragmentBytecode, "fragment", descriptor.label, descriptor.strictMath);
		slot.vertex = entryFunction(slot.vertexLibrary, descriptor.vertexEntryPoint, "vertex", descriptor.label);
		slot.fragment = entryFunction(slot.fragmentLibrary, descriptor.fragmentEntryPoint, "fragment", descriptor.label);
	}
	put(shaders, id, slot);
}

function bindingWritable(binding: GPUShaderBinding): boolean {
	const kind = binding.kind;
	if (kind == "storage-buffer") {
		const bufferType: string = binding.bufferType ?? "";
		if (bufferType == "storage") { return true; }
		if (bufferType == "read-only-storage") { return false; }
		stopOnMember("GPUShaderBinding.bufferType", bufferType);
	}
	if (kind == "storage-texture") {
		const access: string = binding.storageAccess ?? "";
		if (access == "write-only" || access == "read-write") { return true; }
		if (access == "read-only") { return false; }
		stopOnMember("GPUShaderBinding.storageAccess", access);
	}
	return false;
}

function checkBinding(native: NativeBinding): void {
	if (native.kind == BindingKind.StorageTexture && !native.computeStage) {
		stop(`storage texture binding ${native.binding} in a render stage is not ported to metal`);
	}
	if (native.kind == BindingKind.StorageBuffer && native.writable && !native.computeStage) {
		stop(`shader binding ${native.binding} is writable storage in a render stage: not ported to metal`);
	}
	const limit = match (native.kind) {
		BindingKind.Uniform => MAX_STAGE_UNIFORM_BUFFERS,
		BindingKind.Texture => MAX_STAGE_TEXTURES,
		BindingKind.Sampler => MAX_STAGE_SAMPLERS,
		BindingKind.StorageBuffer => GPU_MSL_LENGTHS_SLOT,
		BindingKind.StorageTexture => MAX_STAGE_TEXTURES,
	};
	if (native.nativeSlot < 0 || native.nativeSlot >= limit) {
		stop(`shader binding ${native.binding} has MSL slot ${native.nativeSlot}, outside 0..${limit - 1}`);
	}
}

export function destroyShaderModule(module: GPUShaderModule): void {
	const index = shaderRecords.slotIndex(module.id);
	if (shaders[index].compute != null) {
		mtlReleaseFunction(shaders[index].compute);
		mtlReleaseLibrary(shaders[index].computeLibrary);
	} else {
		mtlReleaseFunction(shaders[index].vertex);
		mtlReleaseFunction(shaders[index].fragment);
		mtlReleaseLibrary(shaders[index].vertexLibrary);
		mtlReleaseLibrary(shaders[index].fragmentLibrary);
	}
	vacate(shaders, module.id);
}

function checkAttribute(shader: int32, location: int32): void {
	for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
		if (shaders[shader].attributes[i].location == location) { return; }
	}
	stopOnMember("vertex attribute shaderLocation (absent from the shader reflection)", `${location}`);
}

// Pipelines are made at createRenderPipeline here, so no draw waits for one.
export function askRenderPipeline(_descriptor: GPURenderPipelineDescriptor): int32 { return 0; }

export function startAskedPipelines(): void {}

export function renderPipelineWaits(_ticket: int32): boolean { return false; }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute != null);
	let slot: PipelineSlot = { shader: descriptor.vertex.module.id };
	mtlPipelineReset();
	mtlPipelineLabel(labelText(descriptor.label));
	describeVertexLayout(s, descriptor, slot);
	describeColorTargets(descriptor);
	const depthFormat = descriptor.depthStencil.format;
	let depthPixel = MTLPixelFormat.Invalid;
	let stencilPixel = MTLPixelFormat.Invalid;
	if (depthFormat != null) {
		const info = formatInfo(depthFormat, "depthStencil.format");
		if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
		depthPixel = info.pixel;
		if (info.stencil) { stencilPixel = info.pixel; }
	}
	const sampleCount = descriptor.multisample.count;
	slot.state = mtlNewPipeline(device, shaders[s].vertex, shaders[s].fragment, depthPixel as int32, stencilPixel as int32, sampleCount);
	if (slot.state == null) {
		const log: string = mtlErrorLog() as string;
		stop(`newRenderPipelineStateWithDescriptor failed for ${labelOf(descriptor.label)}:\n${log}`);
	}
	const stencil = stencilPixel != MTLPixelFormat.Invalid;
	const front: GPUStencilFaceState = descriptor.depthStencil.stencilFront;
	const back: GPUStencilFaceState = descriptor.depthStencil.stencilBack;
	const readMask = stencilMask(descriptor.depthStencil.stencilReadMask);
	const writeMask = stencilMask(descriptor.depthStencil.stencilWriteMask);
	slot.depth = mtlNewDepthState(
		device,
		(depthFormat == null ? MTLCompareFunction.Always : compareFunction(descriptor.depthStencil.depthCompare, "depthStencil.depthCompare")) as int32,
		depthFormat != null && descriptor.depthStencil.depthWriteEnabled ? 1 : 0,
		stencil ? 1 : 0,
		readMask,
		writeMask,
		stencilOperation(front.failOp ?? "", "depthStencil.stencilFront.failOp") as int32,
		stencilOperation(front.depthFailOp ?? "", "depthStencil.stencilFront.depthFailOp") as int32,
		stencilOperation(front.passOp ?? "", "depthStencil.stencilFront.passOp") as int32,
		compareFunction(front.compare, "depthStencil.stencilFront.compare") as int32,
		stencilOperation(back.failOp ?? "", "depthStencil.stencilBack.failOp") as int32,
		stencilOperation(back.depthFailOp ?? "", "depthStencil.stencilBack.depthFailOp") as int32,
		stencilOperation(back.passOp ?? "", "depthStencil.stencilBack.passOp") as int32,
		compareFunction(back.compare, "depthStencil.stencilBack.compare") as int32,
	);
	if (slot.depth == null) { stop(`newDepthStencilStateWithDescriptor failed for ${labelOf(descriptor.label)}`); }
	slot.depthBias = descriptor.depthStencil.depthBias as float32;
	slot.depthBiasSlope = descriptor.depthStencil.depthBiasSlopeScale;
	slot.depthBiasClamp = descriptor.depthStencil.depthBiasClamp;
	slot.primitive = primitiveType(descriptor.primitive.topology);
	slot.cullMode = cullMode(descriptor.primitive.cullMode ?? "none");
	slot.winding = winding(descriptor.primitive.frontFace ?? "ccw");
	slot.depthClamp = descriptor.primitive.unclippedDepth ? 1 : 0;
	slot.wireframe = descriptor.primitive.polygonMode == "line" ? 1 : 0;
	put(pipelines, id, slot);
}

function describeVertexLayout(shader: int32, descriptor: GPURenderPipelineDescriptor, ref slot: PipelineSlot): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const stepMode: string | null = descriptor.vertex.buffers[b].stepMode;
		if (stepMode != null && stepMode != "vertex" && stepMode != "instance") {
			stopOnMember("vertex.buffers stepMode", stepMode);
		}
		let used = false;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const location = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			checkAttribute(shader, location);
			mtlPipelineAttribute(location, vertexFormat(format) as int32, descriptor.vertex.buffers[b].attributes[a].offset, VERTEX_BUFFER_BASE + b);
			used = true;
		}
		const stride = descriptor.vertex.buffers[b].arrayStride;
		if (used || stride != 0) {
			if (stride <= 0) { stop(`vertex.buffers[${b}] has attributes and no arrayStride`); }
			mtlPipelineLayout(VERTEX_BUFFER_BASE + b, stride, stepMode == "instance" ? 1 : 0);
			slot.strides[b] = stride;
		}
	}
}

function describeColorTargets(descriptor: GPURenderPipelineDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		const info = formatInfo(format, `fragment.targets[${i}].format`);
		const color: GPUBlendComponent = descriptor.fragment.targets[i].blend.color;
		const alpha: GPUBlendComponent = descriptor.fragment.targets[i].blend.alpha;
		mtlPipelineColor(
			i,
			info.pixel as int32,
			descriptor.fragment.targets[i].blendEnabled ? 1 : 0,
			blendFactor(color.srcFactor, "blend.color.srcFactor") as int32,
			destinationFactor(color.dstFactor, "blend.color.dstFactor") as int32,
			blendOperation(color.operation ?? "", "blend.color.operation") as int32,
			blendFactor(alpha.srcFactor, "blend.alpha.srcFactor") as int32,
			destinationFactor(alpha.dstFactor, "blend.alpha.dstFactor") as int32,
			blendOperation(alpha.operation ?? "", "blend.alpha.operation") as int32,
			colorWriteMask(descriptor.fragment.targets[i].writeMask),
		);
	}
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	const index = pipelineRecords.slotIndex(pipeline.id);
	if (pipelines[index].compute) {
		mtlReleaseComputePipeline(pipelines[index].computeState);
	} else {
		mtlReleasePipeline(pipelines[index].state);
		mtlReleaseDepthState(pipelines[index].depth);
	}
	vacate(pipelines, pipeline.id);
}

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const l = layoutRecords.slotIndex(descriptor.layout.id);
	const group = layoutRecords.slots[l].group;
	let slot: BindGroupSlot = { group: group };
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0) { continue; }
		slot.entries[slot.entryCount] = entry;
		slot.entryCount += 1;
	}
	const record = bindGroupRecords.slots[slotOf(id)];
	const s = shaderRecords.slotIndex(pipelines[slotOf(record.pipeline)].shader);
	if (group == GPU_UNIFORM_GROUP) {
		for (let u = 0; u < shaders[s].uniformCount; u++) { resolveBinding(slot, record, shaders[s].uniforms[u]); }
	} else {
		for (let r = 0; r < shaders[s].resourceCount; r++) { resolveBinding(slot, record, shaders[s].resources[r]); }
	}
	put(bindGroups, id, slot);
}

function resolveBinding(ref slot: BindGroupSlot, record: BindGroupRecord, binding: NativeBinding): void {
	let e = -1;
	for (let i = 0; i < slot.entryCount; i++) {
		if (slot.entries[i].binding == binding.binding) { e = i; break; }
	}
	let resolved: ResolvedBinding = {
		binding: binding.binding,
		kind: binding.kind,
		vertexStage: binding.vertexStage,
		fragmentStage: binding.fragmentStage,
		nativeSlot: binding.nativeSlot,
		entry: e,
		dynamicIndex: -1,
	};
	if (e >= 0) {
		resolved.offset = slot.entries[e].offset;
		resolved.dynamicIndex = record.dynamicIndex[e];
		if (binding.kind == BindingKind.Texture) {
			resolved.id = slot.entries[e].textureView.id;
		} else if (binding.kind == BindingKind.Sampler) {
			resolved.id = slot.entries[e].sampler.id;
		} else {
			resolved.id = slot.entries[e].buffer.id;
		}
	}
	slot.resolved[slot.resolvedCount] = resolved;
	slot.resolvedCount += 1;
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	const index = bindGroupRecords.slotIndex(bindGroup.id);
	vacate(bindGroups, bindGroup.id);
}

export function createCommandEncoder(): GPUCommandEncoder { return { id: 1 }; }

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(submitted: GPUCommandBuffer): void {
	commitFrame();
}

function commitFrame(): void {
	if (uploads != null) {
		mtlCommit(uploads);
		uploads = NO_COMMAND_BUFFER;
	}
	if (commandBuffer != null) {
		mtlCommitFrame(commandBuffer, currentFrame());
		commandBuffer = NO_COMMAND_BUFFER;
	}
}

function attachmentMember(slot: int32, member: string): string {
	return slot < 0 ? member : `colorAttachments[${slot}].${member}`;
}

function loadAction(loadOp: string | null, slot: int32, member: string): MTLLoadAction {
	const name = loadOp ?? "";
	return match (name) {
		"clear" => MTLLoadAction.Clear,
		"load" => MTLLoadAction.Load,
		_ => stopOnMember(attachmentMember(slot, member), name),
	};
}

function storeAction(storeOp: string | null, resolve: boolean, slot: int32, member: string): MTLStoreAction {
	const name = storeOp ?? "";
	return match (name) {
		"store" => resolve ? MTLStoreAction.StoreAndMultisampleResolve : MTLStoreAction.Store,
		"discard" => resolve ? MTLStoreAction.MultisampleResolve : MTLStoreAction.DontCare,
		_ => stopOnMember(attachmentMember(slot, member), name),
	};
}

export function beginRenderPass(passEncoder: GPUCommandEncoder, descriptor: GPURenderPassDescriptor, extent: GPUExtent3D): GPURenderPassEncoder {
	passShowsScreen = false;
	beginFrame();
	mtlPassReset();
	clearBinds();
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const viewId = descriptor.colorAttachments[i].view.id;
		if (viewId == 0) { continue; }
		const v = viewRecords.slotIndex(viewId);
		const slice = descriptor.colorAttachments[i].depthSlice;
		const resolveId = descriptor.colorAttachments[i].resolveTarget.id;
		const resolve = resolveTexture(v, resolveId);
		const r = resolveId == 0 ? v : viewRecords.slotIndex(resolveId);
		if (viewRecords.slots[v].swapchain) { passShowsScreen = true; }
		const color = descriptor.colorAttachments[i].clearValue;
		mtlPassColor(
			i,
			attachmentNative(v),
			viewRecords.slots[v].baseMip,
			viewRecords.slots[v].baseLayer,
			slice,
			resolve,
			viewRecords.slots[r].baseMip,
			viewRecords.slots[r].baseLayer,
			loadAction(descriptor.colorAttachments[i].loadOp, i, "loadOp") as int32,
			storeAction(descriptor.colorAttachments[i].storeOp, resolve != null, i, "storeOp") as int32,
			color.r,
			color.g,
			color.b,
			color.a,
		);
	}
	const depthView = descriptor.depthStencilAttachment.view.id;
	if (depthView != 0) {
		const v = viewRecords.slotIndex(depthView);
		const info = formatInfo(textureRecords.slots[textureRecords.slotIndex(viewRecords.slots[v].texture)].format, "depth format");
		const attachment = descriptor.depthStencilAttachment;
		mtlPassDepth(
			attachmentNative(v),
			viewRecords.slots[v].baseMip,
			viewRecords.slots[v].baseLayer,
			loadAction(attachment.depthLoadOp, -1, "depthStencilAttachment.depthLoadOp") as int32,
			storeAction(attachment.depthStoreOp, false, -1, "depthStencilAttachment.depthStoreOp") as int32,
			attachment.depthClearValue,
			info.stencil ? 1 : 0,
			info.stencil ? loadAction(attachment.stencilLoadOp, -1, "depthStencilAttachment.stencilLoadOp") as int32 : 0,
			info.stencil ? storeAction(attachment.stencilStoreOp, false, -1, "depthStencilAttachment.stencilStoreOp") as int32 : 0,
			attachment.stencilClearValue & 0xFF,
		);
	}
	if (descriptor.timestampWrites.querySet.id != 0) {
		const q = querySetRecords.slotIndex(descriptor.timestampWrites.querySet.id);
		mtlPassSamples(querySets[q].samples, descriptor.timestampWrites.beginningOfPassWriteIndex, descriptor.timestampWrites.endOfPassWriteIndex);
	}
	if (descriptor.occlusionQuerySet.id != 0) { mtlPassVisibility(querySets[querySetRecords.slotIndex(descriptor.occlusionQuerySet.id)].visibility); }
	openRenderEncoder(descriptor.label);
	mtlSetViewport(encoder, 0.0, 0.0, extent.width, extent.height, 0.0, 1.0);
	bound.appliedPipeline = 0;
	invalidateBindings();
	return { id: 1 };
}

function resolveTexture(colorView: int32, resolveId: uint32): Ptr<MtlTextureImpl> {
	if (viewRecords.slots[colorView].swapchain && resolveId == 0) { return views[colorView].swapchainResolve; }
	if (resolveId == 0) { return NO_TEXTURE; }
	return attachmentNative(viewRecords.slotIndex(resolveId));
}

export function endPass(): void {
	closeRenderEncoder();
	if (passShowsScreen) { mtlPresentDrawable(commandBuffer); }
}

export function setPipeline(pipeline: GPURenderPipeline): void {}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	if (bound.vertexIds[slot] == buffer.id && bound.vertexOffsets[slot] == offset) { return; }
	bound.vertexIds[slot] = buffer.id;
	bound.vertexOffsets[slot] = offset;
	bound.vertexDirty = true;
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	bound.indexType = indexType(format);
	bound.indexBytes = bound.indexType == MTLIndexType.UInt16 ? 2 : 4;
}

export function setBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	if (bindGroup.id == 0) { return; }
	let changed = bound.groupIds[index] != bindGroup.id;
	bound.groupIds[index] = bindGroup.id;
	if (index == GPU_UNIFORM_GROUP) {
		const count = bindGroupRecords.slots[slotOf(bindGroup.id)].dynamicCount;
		for (let i = 0; i < count; i++) {
			if (bound.dynamicOffsets[i] != dynamicOffsets[i]) { changed = true; }
			bound.dynamicOffsets[i] = dynamicOffsets[i];
		}
		if (changed) { bound.uniformsDirty = true; }
	} else if (changed) {
		bound.resourcesDirty = true;
	}
}

// Metal refuses a scissor rect outside the attachment; sokol clips it the same way (_sg_clipi).
export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	mtlSetScissorRect(encoder, x, y, width, height);
}

export function setViewport(x: float32, y: float32, width: float32, height: float32, minDepth: float32, maxDepth: float32): void {
	mtlSetViewport(encoder, x, y, width, height, minDepth, maxDepth);
}

export function setBlendConstant(color: GPUColor): void {
	mtlSetBlendColor(encoder, color.r, color.g, color.b, color.a);
}

export function setStencilReference(reference: uint32): void {
	mtlSetStencilReference(encoder, reference);
}

export function draw(vertexCount: int32, instanceCount: int32, firstVertex: int32, firstInstance: int32): void {
	if (instanceCount == 0) { return; }
	flush();
	mtlDraw(encoder, pipelines[slotOf(boundFacts.pipeline)].primitive as int32, vertexCount, instanceCount, firstVertex, firstInstance);
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	flush();
	const primitive = pipelines[slotOf(boundFacts.pipeline)].primitive as int32;
	const b = bufferRecords.slotIndex(boundFacts.indexBuffer);
	mtlDrawIndexed(
		encoder,
		primitive,
		buffers[b].natives[buffers[b].active],
		bound.indexType as int32,
		boundFacts.indexOffset + (firstIndex as int64) * bound.indexBytes,
		indexCount,
		instanceCount,
		baseVertex,
		firstInstance,
	);
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	flush();
	const primitive = pipelines[slotOf(boundFacts.pipeline)].primitive as int32;
	const indices = liveBuffer(bufferRecords.slotIndex(boundFacts.indexBuffer));
	const records = liveBuffer(slotOf(buffer.id));
	for (let i = 0; i < drawCount; i++) {
		mtlDrawIndexedIndirect(
			encoder,
			primitive,
			indices,
			bound.indexType as int32,
			boundFacts.indexOffset,
			records,
			offset + (i as int64) * GPU_DRAW_INDEXED_INDIRECT_STRIDE,
		);
	}
}


function flush(): void {
	if (bound.appliedPipeline != boundFacts.pipeline) { applyPipeline(); }
	if (bound.vertexDirty) { applyVertexBuffers(); }
	if (bound.resourcesDirty) { applyResources(); }
	if (bound.uniformsDirty) { applyUniforms(); }
}

function applyPipeline(): void {
	const p = slotOf(boundFacts.pipeline);
	mtlSetPipeline(encoder, pipelines[p].state, pipelines[p].depth, pipelines[p].cullMode as int32, pipelines[p].winding as int32, pipelines[p].depthBias, pipelines[p].depthBiasSlope, pipelines[p].depthBiasClamp, pipelines[p].depthClamp, pipelines[p].wireframe);
	bound.appliedPipeline = boundFacts.pipeline;
	invalidateBindings();
}

function clearBinds(): void {
	boundBuffers.setLength(STAGE_COUNT * MAX_STAGE_BUFFERS);
	boundOffsets.setLength(STAGE_COUNT * MAX_STAGE_BUFFERS);
	boundTextures.setLength(STAGE_COUNT * MAX_STAGE_TEXTURES);
	boundSamplers.setLength(STAGE_COUNT * MAX_STAGE_SAMPLERS);
	bufferLengths.setLength(STAGE_COUNT * GPU_MSL_LENGTHS_SLOT);
	bufferLengths.fill(0);
	boundBuffers.fill(NO_BUFFER);
	boundOffsets.fill(0);
	boundTextures.fill(NO_TEXTURE);
	boundSamplers.fill(NO_SAMPLER);
}

function bindBuffer(stage: int32, native: Ptr<MtlBufferImpl>, offset: int64, slot: int32): void {
	const i = stage * MAX_STAGE_BUFFERS + slot;
	if (boundBuffers[i] == native) {
		if (boundOffsets[i] == offset) { return; }
		if (stage == STAGE_VERTEX) {
			mtlSetVertexBufferOffset(encoder, offset, slot);
		} else if (stage == STAGE_FRAGMENT) {
			mtlSetFragmentBufferOffset(encoder, offset, slot);
		} else {
			mtlComputeSetBufferOffset(computeEncoder, offset, slot);
		}
		boundOffsets[i] = offset;
		stats.offsets += 1;
		return;
	}
	if (stage == STAGE_VERTEX) {
		mtlSetVertexBuffer(encoder, native, offset, slot);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentBuffer(encoder, native, offset, slot);
	} else {
		mtlComputeSetBuffer(computeEncoder, native, offset, slot);
	}
	boundBuffers[i] = native;
	boundOffsets[i] = offset;
	stats.buffers += 1;
}

function bindTexture(stage: int32, texture: Ptr<MtlTextureImpl>, slot: int32): void {
	const i = stage * MAX_STAGE_TEXTURES + slot;
	if (boundTextures[i] == texture) { return; }
	if (stage == STAGE_VERTEX) {
		mtlSetVertexTexture(encoder, texture, slot);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentTexture(encoder, texture, slot);
	} else {
		mtlComputeSetTexture(computeEncoder, texture, slot);
	}
	boundTextures[i] = texture;
	stats.textures += 1;
}

function bindSampler(stage: int32, sampler: Ptr<MtlSamplerImpl>, slot: int32): void {
	const i = stage * MAX_STAGE_SAMPLERS + slot;
	if (boundSamplers[i] == sampler) { return; }
	if (stage == STAGE_VERTEX) {
		mtlSetVertexSampler(encoder, sampler, slot);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentSampler(encoder, sampler, slot);
	} else {
		mtlComputeSetSampler(computeEncoder, sampler, slot);
	}
	boundSamplers[i] = sampler;
	stats.samplers += 1;
}

function applyVertexBuffers(): void {
	const p = slotOf(boundFacts.pipeline);
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if (pipelines[p].strides[slot] == 0) { continue; }
		if (boundFacts.vertexBuffers[slot] == 0) { continue; }
		const b = bufferRecords.slotIndex(boundFacts.vertexBuffers[slot]);
		bindBuffer(STAGE_VERTEX, buffers[b].natives[buffers[b].active], boundFacts.vertexOffsets[slot], VERTEX_BUFFER_BASE + slot);
	}
	bound.vertexDirty = false;
}


function noteLength(stage: int32, slot: int32, bytes: int64): void {
	bufferLengths[stage * GPU_MSL_LENGTHS_SLOT + slot] = bytes as uint32;
}

// The storage lengths MSL reads at GPU_MSL_LENGTHS_SLOT (Dawn's StorageBufferLengthTracker, set
// with setBytes as Dawn's ImmediatesTracker uploads them).
function pushLengths(stage: int32): void {
	const at = stage * GPU_MSL_LENGTHS_SLOT;
	const bytes = (GPU_MSL_LENGTHS_SLOT * 4) as int64;
	if (stage == STAGE_VERTEX) {
		mtlSetVertexBytes(encoder, bufferLengths[at], bytes, GPU_MSL_LENGTHS_SLOT);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentBytes(encoder, bufferLengths[at], bytes, GPU_MSL_LENGTHS_SLOT);
	} else {
		mtlComputeSetBytes(computeEncoder, bufferLengths[at], bytes, GPU_MSL_LENGTHS_SLOT);
	}
}

function applyResources(): void {
	const s = shaderRecords.slotIndex(pipelines[slotOf(boundFacts.pipeline)].shader);
	bound.resourcesDirty = false;
	if (shaders[s].resourceCount == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]);
	let vertexLengths = false;
	let fragmentLengths = false;
	for (let r = 0; r < bindGroups[g].resolvedCount; r++) {
		const binding = bindGroups[g].resolved[r];
		if (binding.entry < 0) { entryOf(bindGroups[g], binding.binding); }
		if (binding.kind == BindingKind.Texture) {
			const texture = viewNative(viewRecords.slotIndex(binding.id));
			if (binding.vertexStage) { bindTexture(STAGE_VERTEX, texture, binding.nativeSlot); }
			if (binding.fragmentStage) { bindTexture(STAGE_FRAGMENT, texture, binding.nativeSlot); }
		} else if (binding.kind == BindingKind.StorageBuffer) {
			const b = bufferRecords.slotIndex(binding.id);
			const native = liveBuffer(b);
			const bytes = entryBytes(bindGroups[g].entries[entryOf(bindGroups[g], binding.binding)], bufferRecords.slots[b].size);
			if (binding.vertexStage) {
				bindBuffer(STAGE_VERTEX, native, binding.offset, binding.nativeSlot);
				noteLength(STAGE_VERTEX, binding.nativeSlot, bytes);
				vertexLengths = true;
			}
			if (binding.fragmentStage) {
				bindBuffer(STAGE_FRAGMENT, native, binding.offset, binding.nativeSlot);
				noteLength(STAGE_FRAGMENT, binding.nativeSlot, bytes);
				fragmentLengths = true;
			}
		} else {
			const sampler = samplers[samplerRecords.slotIndex(binding.id)].native;
			if (binding.vertexStage) { bindSampler(STAGE_VERTEX, sampler, binding.nativeSlot); }
			if (binding.fragmentStage) { bindSampler(STAGE_FRAGMENT, sampler, binding.nativeSlot); }
		}
	}
	if (vertexLengths) { pushLengths(STAGE_VERTEX); }
	if (fragmentLengths) { pushLengths(STAGE_FRAGMENT); }
}

function applyUniforms(): void {
	const s = shaderRecords.slotIndex(pipelines[slotOf(boundFacts.pipeline)].shader);
	bound.uniformsDirty = false;
	if (shaders[s].uniformCount == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]);
	for (let u = 0; u < bindGroups[g].resolvedCount; u++) {
		const binding = bindGroups[g].resolved[u];
		if (binding.entry < 0) { entryOf(bindGroups[g], binding.binding); }
		const offset = (boundFacts.dynamicOffsets[binding.dynamicIndex] as int64) + binding.offset;
		const native = liveBuffer(bufferRecords.slotIndex(binding.id));
		if (binding.vertexStage) { bindBuffer(STAGE_VERTEX, native, offset, binding.nativeSlot); }
		if (binding.fragmentStage) { bindBuffer(STAGE_FRAGMENT, native, offset, binding.nativeSlot); }
	}
}

function copyDestinationBuffer(buffer: GPUBuffer): int32 {
	const index = bufferRecords.slotIndex(buffer.id);
	buffers[index].inPlace = true;
	return index;
}

function copyableTexture(info: GPUTexelCopyTextureInfo, member: string): int32 {
	const index = textureRecords.slotIndex(info.texture.id);
	if (textureRecords.slots[index].swapchainView != 0 && textures[index].native == null) { stop(`${member}: the swapchain texture has no back buffer to copy`); }
	return index;
}

function texelCopyBytes(index: int32, member: string, writes: boolean, copy: GPUTexelCopyTextureInfo, size: GPUExtent3D): int32 {
	const format = formatInfo(textureRecords.slots[index].format, "texture format");
	if (format.depth) {
		checkedDepthTexelCopy(member, textureRecords.slots[index].id, textureRecords.slots[index].format, format.stencil, writes, textureRecords.slots[index].width, textureRecords.slots[index].height, copy.mipLevel, size);
	}
	return format.blockBytes;
}

function liveTexture(index: int32): Ptr<MtlTextureImpl> {
	textures[index].gpuUseFrame = currentFrame();
	return textures[index].native;
}
function liveBuffer(index: int32): Ptr<MtlBufferImpl> { return buffers[index].natives[buffers[index].active]; }

export function copyBufferToBuffer(source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	const from = bufferRecords.slotIndex(source.id);
	const to = copyDestinationBuffer(destination);
	beginFrame();
	mtlBlitBufferToBuffer(commandBuffer, liveBuffer(from), sourceOffset, liveBuffer(to), destinationOffset, size);
	buffers[from].gpuUseFrame = currentFrame();
	buffers[to].gpuUseFrame = currentFrame();
}

export function copyTextureToBuffer(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyBufferInfo, size: GPUExtent3D): void {
	const from = copyableTexture(source, "copyTextureToBuffer source");
	const to = copyDestinationBuffer(destination.buffer);
	const blockBytes = texelCopyBytes(from, "copyTextureToBuffer source", false, source, size);
	const bytesPerRow = checkedTexelBufferLayout("copyTextureToBuffer destination", blockBytes, bufferRecords.slots[to].size, destination, size);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	const imageBytes = (bytesPerRow as int64) * (rowsPerImage as int64);
	beginFrame();
	if (textureRecords.slots[from].volume) {
		mtlBlitTextureToBuffer(commandBuffer, liveTexture(from), 0, source.mipLevel, source.origin.x, source.origin.y, source.origin.z, size.width, size.height, size.depthOrArrayLayers, liveBuffer(to), destination.offset, bytesPerRow, imageBytes as int32);
	} else {
		for (let i = 0; i < size.depthOrArrayLayers; i++) {
			mtlBlitTextureToBuffer(commandBuffer, liveTexture(from), source.origin.z + i, source.mipLevel, source.origin.x, source.origin.y, 0, size.width, size.height, 1, liveBuffer(to), destination.offset + imageBytes * (i as int64), bytesPerRow, (bytesPerRow * size.height));
		}
	}
	buffers[to].gpuUseFrame = currentFrame();
}

export function copyBufferToTexture(source: GPUTexelCopyBufferInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const to = copyableTexture(destination, "copyBufferToTexture destination");
	const blockBytes = texelCopyBytes(to, "copyBufferToTexture destination", true, destination, size);
	const bytesPerRow = checkedTexelBufferLayout("copyBufferToTexture source", blockBytes, bufferRecords.slots[from].size, source, size);
	const rowsPerImage = source.rowsPerImage == 0 ? size.height : source.rowsPerImage;
	const imageBytes = (bytesPerRow as int64) * (rowsPerImage as int64);
	beginFrame();
	if (textureRecords.slots[to].volume) {
		mtlBlitBufferToTexture(commandBuffer, liveBuffer(from), source.offset, bytesPerRow, imageBytes as int32, size.width, size.height, size.depthOrArrayLayers, liveTexture(to), 0, destination.mipLevel, destination.origin.x, destination.origin.y, destination.origin.z);
	} else {
		for (let i = 0; i < size.depthOrArrayLayers; i++) {
			mtlBlitBufferToTexture(commandBuffer, liveBuffer(from), source.offset + imageBytes * (i as int64), bytesPerRow, 0, size.width, size.height, 1, liveTexture(to), destination.origin.z + i, destination.mipLevel, destination.origin.x, destination.origin.y, 0);
		}
	}
	buffers[from].gpuUseFrame = currentFrame();
}

export function copyTextureToTexture(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const from = copyableTexture(source, "copyTextureToTexture source");
	const to = copyableTexture(destination, "copyTextureToTexture destination");
	beginFrame();
	if (textureRecords.slots[from].volume) {
		mtlBlitTextureToTexture(commandBuffer, liveTexture(from), 0, source.mipLevel, source.origin.x, source.origin.y, source.origin.z, size.width, size.height, size.depthOrArrayLayers, liveTexture(to), 0, destination.mipLevel, destination.origin.x, destination.origin.y, destination.origin.z);
		return;
	}
	for (let i = 0; i < size.depthOrArrayLayers; i++) {
		mtlBlitTextureToTexture(commandBuffer, liveTexture(from), source.origin.z + i, source.mipLevel, source.origin.x, source.origin.y, 0, size.width, size.height, 1, liveTexture(to), destination.origin.z + i, destination.mipLevel, destination.origin.x, destination.origin.y, 0);
	}
}

// A mappable buffer is shared storage, so a mapped range is the buffer's own bytes once the GPU
// work that wrote them is done. The wait is on the frame that last used the buffer, never on a
// later one, so a read a frame or more behind does not wait for the frames since.
export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	const index = bufferRecords.slotIndex(buffer.id);
	if (buffers[index].gpuUseFrame >= 0) {
		if (commandBuffer != null && buffers[index].gpuUseFrame == currentFrame()) {
			stop(`mapAsync on GPUBuffer ${buffer.id} would wait for the frame's command buffer, which is not committed: submit the copy first`);
		}
		if (mtlWaitFrame(buffers[index].gpuUseFrame) == 0) { stop(`mapAsync on GPUBuffer ${buffer.id}: the command buffer that wrote it failed`); }
	}
}

// A copy of the mapped bytes: WebGPU's ArrayBuffer view has no MetaScript counterpart on a native pointer.
export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	let bytes: Vec<uint8> = new Array(length);
	mtlCopyOut(liveBuffer(bufferRecords.slotIndex(buffer.id)), offset, bytes[0], length);
	return bytes;
}

export function writeMappedRange<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	mtlCopyIn(liveBuffer(bufferRecords.slotIndex(buffer.id)), offset, data[0], (data.length as int64) * (sizeof T as int64));
}
export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = descriptor.compute.entryPoint == "" ? "_main" : descriptor.compute.entryPoint;
	checkedComputeModule(shaders[s].compute != null, entry, shaders[s].computeEntry);
	const state = mtlNewComputePipeline(device, shaders[s].compute, labelText(descriptor.label));
	if (state == null) {
		const log: string = mtlErrorLog() as string;
		stop(`newComputePipelineStateWithDescriptor failed for ${labelOf(descriptor.label)}:\n${log}`);
	}
	const size: int32[3] = shaders[s].workgroup;
	const invocations = mtlComputeMaxThreads(state);
	if (size[0] * size[1] * size[2] > invocations) {
		stop(`workgroupSize ${size[0]}x${size[1]}x${size[2]} is over the ${invocations} invocations this compute pipeline can run`);
	}
	const slot: PipelineSlot = { shader: descriptor.compute.module.id, compute: true, computeState: state };
	put(pipelines, id, slot);
}

export function beginComputePass(passEncoder: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	if (descriptor.timestampWrites.querySet.id != 0) {
		stop("GPUComputePassDescriptor.timestampWrites is not ported to metal: a compute pass's counter sample is not written before a resolve that follows it in the same command buffer");
	}
	beginFrame();
	openComputeEncoder(descriptor.label);
	computeStale = false;
	settleTurns();
	clearBinds();
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	computeStale = true;
}

export function setComputeBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	computeStale = true;
}

function applyCompute(): int32 {
	const p = slotOf(boundFacts.pipeline);
	const s = shaderRecords.slotIndex(pipelines[p].shader);
	if (computeStale) {
		computeStale = false;
		mtlComputeSetPipeline(computeEncoder, pipelines[p].computeState);
		if (shaders[s].uniformCount > 0) {
			applyComputeUniforms(s, bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]));
		}
		if (shaders[s].resourceCount > 0) {
			applyComputeResources(s, bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]));
		}
	}
	return s;
}

function applyComputeUniforms(s: int32, g: int32): void {
	for (let u = 0; u < shaders[s].uniformCount; u++) {
		const e = entryOf(bindGroups[g], shaders[s].uniforms[u].binding);
		const offset = (boundFacts.dynamicOffsets[bindGroupRecords.slots[g].dynamicIndex[e]] as int64) + bindGroups[g].entries[e].offset;
		const b = bufferRecords.slotIndex(bindGroups[g].entries[e].buffer.id);
		bindBuffer(STAGE_COMPUTE, buffers[b].natives[buffers[b].active], offset, shaders[s].uniforms[u].nativeSlot);
	}
}

function applyComputeResources(s: int32, g: int32): void {
	let lengths = false;
	for (let r = 0; r < shaders[s].resourceCount; r++) {
		const binding: NativeBinding = shaders[s].resources[r];
		const entry: GPUBindGroupEntry = bindGroups[g].entries[entryOf(bindGroups[g], binding.binding)];
		if (binding.kind == BindingKind.Sampler) {
			bindSampler(STAGE_COMPUTE, samplers[samplerRecords.slotIndex(entry.sampler.id)].native, binding.nativeSlot);
		} else if (binding.kind == BindingKind.StorageBuffer) {
			const b = bufferRecords.slotIndex(entry.buffer.id);
			bindBuffer(STAGE_COMPUTE, liveBuffer(b), entry.offset, binding.nativeSlot);
			noteLength(STAGE_COMPUTE, binding.nativeSlot, entryBytes(entry, bufferRecords.slots[b].size));
			lengths = true;
		} else {
			bindTexture(STAGE_COMPUTE, viewNative(viewRecords.slotIndex(entry.textureView.id)), binding.nativeSlot);
		}
	}
	if (lengths) { pushLengths(STAGE_COMPUTE); }
}

function meets(ref turns: DispatchTurns, writes: boolean): boolean {
	const met = turns.wrote > settledTurn && turns.wrote < dispatchTurn ||
		writes && turns.read > settledTurn && turns.read < dispatchTurn;
	if (writes) { turns.wrote = dispatchTurn; } else { turns.read = dispatchTurn; }
	return met;
}

function settleTurns(): void { settledTurn = dispatchTurn - 1; }

function nextTurn(): void { dispatchTurn += 1; }

// A pass's dispatches run side by side, but for one that reads what an earlier one wrote, or writes what
// it read or wrote: that one waits for all before it, as WebGPU orders a dispatch's usage scope.
function waitForEarlier(s: int32, indirect: int32): void {
	let waits = indirect >= 0 && meets(buffers[indirect].turns, false);
	const g = shaders[s].resourceCount > 0 ? bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]) : 0;
	for (let r = 0; r < shaders[s].resourceCount; r++) {
		const binding = shaders[s].resources[r];
		if (binding.kind == BindingKind.Sampler) { continue; }
		const entry = bindGroups[g].entries[entryOf(bindGroups[g], binding.binding)];
		const met = binding.kind == BindingKind.StorageBuffer ?
			meets(buffers[bufferRecords.slotIndex(entry.buffer.id)].turns, binding.writable) :
			meets(textures[textureRecords.slotIndex(viewRecords.slots[viewRecords.slotIndex(entry.textureView.id)].texture)].turns, binding.writable);
		waits = waits || met;
	}
	if (waits) {
		mtlComputeBarrier(computeEncoder);
		settleTurns();
	}
	nextTurn();
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	const s = applyCompute();
	if (x == 0 || y == 0 || z == 0) { return; }
	waitForEarlier(s, -1);
	const size: int32[3] = shaders[s].workgroup;
	mtlDispatch(computeEncoder, x, y, z, size[0], size[1], size[2]);
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	const b = slotOf(buffer.id);
	const s = applyCompute();
	waitForEarlier(s, b);
	const size: int32[3] = shaders[s].workgroup;
	mtlDispatchIndirect(computeEncoder, liveBuffer(b), offset, size[0], size[1], size[2]);
}

export function endComputePass(): void { closeComputeEncoder(); }

export function limits(): GPUSupportedLimits {
	const maxBuffer = mtlMaxBufferLength(device);
	const threadsX = mtlMaxThreadsPerThreadgroup(device, 0);
	return {
		maxTextureDimension1D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension2D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension3D: MAX_TEXTURE_DIMENSION_3D,
		maxTextureArrayLayers: MAX_TEXTURE_ARRAY_LAYERS,
		maxBindGroups: GPU_RESOURCE_GROUP + 1,
		maxSampledTexturesPerShaderStage: Math.min(MAX_STAGE_TEXTURES, GPU_MAX_STAGE_BINDINGS),
		maxSamplersPerShaderStage: Math.min(MAX_STAGE_SAMPLERS, GPU_MAX_STAGE_BINDINGS),
		maxStorageBuffersPerShaderStage: GPU_MAX_STAGE_BINDINGS,
		maxStorageBuffersInVertexStage: GPU_MAX_STAGE_BINDINGS,
		maxStorageTexturesPerShaderStage: GPU_MAX_STAGE_BINDINGS,
		maxUniformBuffersPerShaderStage: Math.min(MAX_STAGE_UNIFORM_BUFFERS, GPU_MAX_UNIFORM_BLOCKS),
		maxUniformBufferBindingSize: maxBuffer,
		maxStorageBufferBindingSize: maxBuffer,
		maxVertexBuffers: GPU_MAX_VERTEX_BUFFERS,
		maxVertexAttributes: GPU_MAX_VERTEX_ATTRIBUTES,
		maxColorAttachments: GPU_MAX_COLOR_ATTACHMENTS,
		maxComputeWorkgroupSizeX: threadsX,
		maxComputeWorkgroupSizeY: mtlMaxThreadsPerThreadgroup(device, 1),
		maxComputeWorkgroupSizeZ: mtlMaxThreadsPerThreadgroup(device, 2),
		maxComputeInvocationsPerWorkgroup: threadsX,
		maxComputeWorkgroupsPerDimension: MAX_DISPATCH_GROUPS,
		minUniformBufferOffsetAlignment: UNIFORM_OFFSET_ALIGNMENT,
		minStorageBufferOffsetAlignment: STORAGE_OFFSET_ALIGNMENT,
	};
}

export function features(): GPUSupportedFeatures {
	let bits: uint32 = featureBit("float32-blendable");
	if (mtlSupportsTimestamps(device) == 1) { bits |= featureBit("timestamp-query"); }
	if (mtlSupportsFloat32Filtering(device) == 1) { bits |= featureBit("float32-filterable"); }
	if (mtlSupportsRg11b10Render(device) == 1) { bits |= featureBit("rg11b10ufloat-renderable"); }
	if (mtlSupportsIndirectBaseInstance(device) == 1) { bits |= featureBit("indirect-first-instance"); }
	if (mtlSupportsDepthClipControl(device) == 1) { bits |= featureBit("depth-clip-control"); }
	if (mtlSupportsPolygonModeLine(device) == 1) { bits |= featureBit("polygon-mode-line"); }
	if (mtlSupportsBc(device) == 1) { bits |= featureBit("texture-compression-bc"); }
	if (mtlSupportsEtc2(device) == 1) { bits |= featureBit("texture-compression-etc2"); }
	if (mtlSupportsAstc(device) == 1) { bits |= featureBit("texture-compression-astc"); }
	return { bits: bits };
}

// Outside a pass a group lives on the frame's command buffer, inside one on the pass's encoder,
// so a pass cannot pop a group it did not push.
export function pushDebugGroup(label: string): void {
	if (renderPassOpen()) {
		mtlEncoderPushDebugGroup(encoder, label);
	} else if (computePassOpen()) {
		mtlEncoderPushDebugGroup(computeEncoder, label);
	} else {
		beginFrame();
		mtlPushDebugGroup(commandBuffer, label);
	}
}

export function popDebugGroup(): void {
	if (renderPassOpen()) {
		mtlEncoderPopDebugGroup(encoder);
	} else if (computePassOpen()) {
		mtlEncoderPopDebugGroup(computeEncoder);
	} else {
		mtlPopDebugGroup(commandBuffer);
	}
}

// A command buffer has no signpost, so a marker outside a pass is an empty group.
export function insertDebugMarker(label: string): void {
	if (renderPassOpen()) {
		mtlEncoderInsertSignpost(encoder, label);
	} else if (computePassOpen()) {
		mtlEncoderInsertSignpost(computeEncoder, label);
	} else {
		beginFrame();
		mtlPushDebugGroup(commandBuffer, label);
		mtlPopDebugGroup(commandBuffer);
	}
}

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const kind: string = descriptor.type ?? "";
	const timestamp = kind == "timestamp";
	let slot: QuerySetSlot = {
		samples: NO_SAMPLE_BUFFER,
		visibility: NO_BUFFER,
	};
	if (timestamp) {
		slot.samples = mtlNewSampleBuffer(device, descriptor.count, labelText(descriptor.label));
		if (slot.samples == null) {
			const log: string = mtlErrorLog() as string;
			stop(`newCounterSampleBufferWithDescriptor failed for ${labelOf(descriptor.label)}:\n${log}`);
		}
	} else {
		slot.visibility = mtlNewMappableBuffer(device, (descriptor.count as int64) * QUERY_BYTES, 0);
		if (slot.visibility == null) { stop(`newBufferWithLength failed for ${labelOf(descriptor.label)}`); }
		mtlSetLabel(slot.visibility as Ptr<void>, labelText(descriptor.label));
	}
	put(querySets, id, slot);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	const index = querySetRecords.slotIndex(querySet.id);
	if (querySetRecords.slots[index].timestamp) {
		mtlReleaseSampleBuffer(querySets[index].samples);
	} else {
		mtlReleaseBuffer(querySets[index].visibility);
	}
	vacate(querySets, querySet.id);
}

// A timestamp resolves in the counters' own ticks, which are nanoseconds on the devices
// features() reports timestamp-query for (an Intel GPU's tick is 83.333 ns and is refused).
export function resolveQuerySet(querySet: GPUQuerySet, firstQuery: int32, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	const q = querySetRecords.slotIndex(querySet.id);
	const b = bufferRecords.slotIndex(destination.id);
	const bytes = (queryCount as int64) * QUERY_BYTES;
	beginFrame();
	if (querySetRecords.slots[q].timestamp) {
		mtlResolveCounters(commandBuffer, querySets[q].samples, firstQuery, queryCount, liveBuffer(b), destinationOffset);
	} else {
		mtlBlitBufferToBuffer(commandBuffer, querySets[q].visibility, (firstQuery as int64) * QUERY_BYTES, liveBuffer(b), destinationOffset, bytes);
	}
	buffers[b].gpuUseFrame = currentFrame();
}

export function beginOcclusionQuery(queryIndex: int32): void {
	mtlSetVisibility(encoder, 1, (queryIndex as int64) * QUERY_BYTES);
}

export function endOcclusionQuery(): void {
	mtlSetVisibility(encoder, 0, (occlusionQueryIndex() as int64) * QUERY_BYTES);
}
