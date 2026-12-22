// The GPU door on Void's WebGPU-shaped layer (docs/GPU.md): the door's contract, kept so the
// render layers above see no change, with sokol's own mechanisms for what WebGPU leaves to the
// caller (uniform ring, bind group cache).

import { slotOf } from "../webgpu/pool.ms";
import {
	GPUBindGroup,
	GPUAddressMode,
	GPUBindGroupDescriptor,
	GPUBindGroupLayout,
	GPUBlendFactor,
	GPUCanvasConfiguration,
	GPUBlendOperation,
	GPUBuffer,
	GPUBufferDescriptor,
	GPUBufferUsage,
	GPUMapMode,
	GPUPassTimestampWrites,
	GPUCommandEncoder,
	GPUComputePipeline,
	GPUCompareFunction,
	GPUCullMode,
	GPUDevice,
	GPUExtent3D,
	GPUFilterMode,
	GPUMipmapFilterMode,
	GPUIndexFormat,
	GPULoadOp,
	GPURenderPassDepthStencilAttachment,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUSampler,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUStencilFaceState,
	GPUStencilOperation,
	GPUStoreOp,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
	GPUVertexBufferLayout,
	GPUVertexFormat,
	GPUVertexStepMode,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_NO_QUERY_INDEX,
	GPU_UNIFORM_GROUP,
	GPU_RESOURCE_GROUP,
	DUMMY_SAMPLER_BINDING,
	TextureFormatFacts,
	alignedToBlock,
	compressionFeature,
	isCompressedFormat,
	textureFormatFacts,
} from "../webgpu/types.ms";
import {
	GPUNativeEnvironment,
	GPUNativeSwapchain,
	getCurrentDepthTexture,
	getCurrentTexture,
	requestDevice,
} from "../webgpu/device.ms";
import {
	voidSwapchainDepthStencilView,
	voidSwapchainHeight,
	voidSwapchainRenderView,
	voidSwapchainResolveView,
	voidSwapchainRotation,
	voidSwapchainSampleCount,
	voidSwapchainWidth,
} from "../platform/swapchainFrame";
import { stop } from "./stop";
import {
	GPU_TIMER_ON,
	timerBufferCount,
	timerBuild,
	timerEnable,
	timerFrameEnd,
	timerPassWrites,
	timerResultCount,
	timerResultFrame,
	timerResultLabel,
	timerResultMs,
	timerState,
} from "./gpuTimer";
import { Feature, featureSetup, requireFeature } from "./feature";
import { Vec4 } from "../math/vec4";
import {
	Blend,
	Compare,
	Face,
	FilterMode,
	Operation,
	RenderState,
	Stencil,
	StencilFace,
	StencilOp,
	Wrap,
} from "./state";
import {
	DOOR_BINDING_INDEX_BUFFER,
	DOOR_BINDING_LENGTH,
	DOOR_BINDING_SAMPLER,
	DOOR_BINDING_VERTEX_BUFFER,
	DOOR_BINDING_VIEW,
} from "./doorWords.ms";

export const DOOR_UNIFORM_SLOTS: int32 = 8;
export const DOOR_MAX_COLOR_ATTACHMENTS: int32 = 4;
const VIEW_SLOTS: int32 = 16;
export const DOOR_VIEW_SLOTS: int32 = VIEW_SLOTS;
const PASS_VIEW_SLOTS: int32 = 5;
const SAMPLER_SLOTS: int32 = 16;
export const DOOR_SAMPLER_SLOTS: int32 = SAMPLER_SLOTS;
const SAMPLER_BINDING_BASE: int32 = 32;
export const DOOR_SAMPLER_BINDING_BASE: int32 = SAMPLER_BINDING_BASE;
const UNIFORM_RING_FIRST_BYTES: int64 = 64 * 1024;
const UNIFORM_ALIGNMENT: int64 = 256;
const BIND_GROUP_CACHE: int32 = 1024;
const CUBE_FACES: int32 = 6;

// Default is the swapchain's own format, for pipelines drawn to the screen. The ordinals are
// door.h's DOOR_PIXEL_FORMAT_*.
export enum PixelFormat {
	None,
	Default,
	Rgba8,
	Depth,
	Bgra8,
	DepthStencil,
	Rgba16f,
	R8,
	Rgba32f,
	Rgba32ui,
	R16f,
	R32f,
	Rg16f,
	Rg32f,
	Rgb10a2,
	Rg11b10,
	Bc1,
	Bc3,
	Bc4,
	Bc5,
	Bc7,
	Etc2Rgb8,
	Etc2Rgba8,
	EacR11,
	EacRg11,
	Astc4x4,
}

export enum LoadAction {
	Clear,
	Load,
	DontCare,
}

// A depth attachment left at DontCare is discarded at the end of the pass on Metal and WebGPU:
// a depth read later needs Store.
export enum StoreAction {
	Store,
	DontCare,
}

export enum PassState {
	None,
	Target,
	Screen,
	Compute,
}

export enum IndexType {
	None,
	Uint16,
	Uint32,
}

export struct TargetLayout {
	color0: PixelFormat;
	color1: PixelFormat;
	color2: PixelFormat;
	color3: PixelFormat;
	depth: PixelFormat;
	sampleCount: int32;
}

export struct ColorAttachment {
	view: uint32;
	format: PixelFormat;
	load: LoadAction;
	clear: Vec4;
	generation: int32;
}

export struct DepthAttachment {
	view: uint32;
	format: PixelFormat;
	load: LoadAction;
	store: StoreAction;
	clear: float32;
	// The value a DepthStencil view's stencil is cleared to; null loads it. The store follows
	// `store`.
	stencilClear: uint8 | null;
	generation: int32;
}

export struct PipelineDescriptor {
	shader: uint32;
	layout: int32;
	state: RenderState;
	targets: TargetLayout;
	indexType: IndexType;
}

export struct DoorLayout { buffers: GPUVertexBufferLayout[GPU_MAX_VERTEX_BUFFERS]; }

export struct DoorProgram {
	source: (index: int32) => GPUShaderModuleDescriptor;
	reflection: (index: int32) => GPUShaderModuleDescriptor;
	index: int32;
	layout: int32;
	derived: boolean;
	uniformMask: uint32;
	uniformBytes: int32[DOOR_UNIFORM_SLOTS];
	textureMask: uint32;
	samplerMask: uint32;
	storageMask: uint32;
}

// A storage buffer bound to a render program's slot, as WebGPU's GPUBufferBinding: `size` 0 is the
// rest of the buffer past `offset`.
export struct DoorStorageBinding { buffer: uint32; offset: int64; size: int64; }

struct PipelineRecord {
	pipeline: GPURenderPipeline;
	indexFormat: GPUIndexFormat;
	indexed: boolean;
	uniformMask: uint32;
	textureMask: uint32;
	samplerMask: uint32;
	storageMask: uint32;
	uniformBytes: int32[DOOR_UNIFORM_SLOTS];
	uniformGroup: GPUBindGroup;
	groupRing: uint32;
	stenciled: boolean;
}

struct ShaderRecord { module: GPUShaderModule; program: int32; }

struct BindKey {
	pipeline: uint32;
	views: uint32[VIEW_SLOTS];
	samplers: uint32[SAMPLER_SLOTS];
	storage: uint32;
	offsets: int64[VIEW_SLOTS];
	sizes: int64[VIEW_SLOTS];
}

struct BindEntry {
	key: BindKey;
	group: GPUBindGroup;
	nextOfHash: int32;
	usedBefore: int32;
	usedAfter: int32;
}

// What the open pass holds from the last applyBindings: a word equal to its slot here is bound
// already. Anything that changes the pipeline or destroys a handle clears `valid`, so the next
// apply sets everything again and the device checks it.
struct AppliedBindings {
	valid: boolean;
	words: uint32[DOOR_BINDING_LENGTH];
	offsets: int32[GPU_MAX_VERTEX_BUFFERS];
}

// A view's class by pool slot, kept with the id it was read for: a live view keeps its texture, so
// its format and usage never change, and a destroy clears the entry.
struct ViewClass { view: uint32; colorAttachment: boolean; }

// By pool slot of the buffer, kept with the id it was made for and the buffer's size, which never
// changes.
struct AppendCursor { buffer: uint32; frame: uint32; position: int64; size: int64; }

let device: GPUDevice = { id: 0, queue: { id: 0 } };
let layouts: Vec<DoorLayout> = [];
let programs: Vec<DoorProgram> = [];
let shaders: Vec<ShaderRecord> = [];
let pipelines: Vec<PipelineRecord> = [];
// The index in `pipelines` plus one of each pipeline by its pool slot, 0 for none.
let pipelineSlots: Vec<int32> = [];
let bindCache: Vec<BindEntry> = [];
let bindHeads: Vec<int32> = [];
let oldestBind: int32 = -1;
let newestBind: int32 = -1;
let appendCursors: Vec<AppendCursor> = [];
let applied: AppliedBindings = { valid: false };
let viewClasses: Vec<ViewClass> = [];
// The screen pass's descriptor, built when the swapchain's view ids change: a frame refreshes
// only the clear color and the timestamp writes.
let screenPass: GPURenderPassDescriptor = { label: null } as GPURenderPassDescriptor;
let screenDepth: uint32 = 0;
let turnedColor: GPUTexture = { id: 0 };
let turnedResolve: GPUTexture = { id: 0 };
let turnedDepth: GPUTexture = { id: 0 };
let turnedColorView: GPUTextureView = { id: 0 };
let turnedResolveView: GPUTextureView = { id: 0 };
let turnedDepthView: GPUTextureView = { id: 0 };
let turnedSamples: int32 = 0;
let screenTurn: int32 = 0;
let generation: int32 = 1;
let everSetUp = false;
let uniformRing: GPUBuffer = { id: 0 };
let uniformRingBytes: int64 = 0;
let uniformCursor: int64 = 0;
let uniformSlotRings: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
const retiredUniformRings: uint32[] = [];
const retiredUniformGroups: uint32[] = [];
let uniformOffsets: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
// Per slot, which apply last wrote it (counted from 1) and 0 when none has since the pipeline last
// changed: a block applied once stays bound for every draw of that pipeline.
let uniformStamps: int32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
let uniformStampCounter: int32 = 0;
let dynamicOffsets: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];

function clearUniformSlots(): void {
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		uniformOffsets[s] = 0;
		uniformStamps[s] = 0;
		uniformSlotRings[s] = 0;
	}
}
let encoder: GPUCommandEncoder = { id: 0 };
let pass: GPURenderPassEncoder = { id: 0 };
let current: int32 = -1;
// The stencil reference the open pass has set: 0 at a pass's begin, as on every backend.
let stencilReference: uint8 = 0;
let openPass: PassState = PassState.None;
let passViews: uint32[PASS_VIEW_SLOTS] = [0, 0, 0, 0, 0];
let passWidth: int32 = 0;
let passHeight: int32 = 0;
// Cube images by id, so a texture view of one samples it as a cube, as sokol's does.
let cubeImages: Vec<uint32> = [];
// Depth array images by id, so a texture view of one samples every layer, as sokol's does.
let arrayImages: Vec<uint32> = [];

struct DataImage {
	id: uint32;
	width: int32;
	height: int32;
	format: PixelFormat;
}

let dataImages: Vec<DataImage> = [];

// The platform hands its device over once it exists, and again after a device loss; ids made
// before a new setup are stale, which doorContextGeneration tells the layers above. It starts at
// 1 and only a setup after the first moves it, as bridgeWin.c and bridgeWeb.c counted, so 0 stays
// the generation nothing current carries.
export function doorSetup(
	nativeDevice: Ptr<void> | null,
	nativeContext: Ptr<void> | null,
	colorFormat: int32,
	depthFormat: int32,
	sampleCount: int32,
): void {
	let environment: GPUNativeEnvironment = {
		device: nativeDevice,
		context: nativeContext,
		colorFormat: textureFormatOf(colorFormat as PixelFormat),
		sampleCount,
	};
	if ((depthFormat as PixelFormat) != PixelFormat.None) {
		environment.depthFormat = textureFormatOf(depthFormat as PixelFormat);
	}
	doorSetupWith(environment);
}

function makeUniformRing(size: int64): GPUBuffer {
	return device.createBuffer({
		label: "uniforms",
		size,
		usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
		transient: true,
	});
}

export function doorSetupWith(environment: GPUNativeEnvironment): void {
	device = requestDevice(environment);
	shaders.length = 0;
	pipelines.length = 0;
	pipelineSlots.length = 0;
	bindCache.length = 0;
	bindHeads.length = 0;
	oldestBind = -1;
	newestBind = -1;
	appendCursors.length = 0;
	viewClasses.length = 0;
	screenPass = { label: null } as GPURenderPassDescriptor;
	screenDepth = 0;
	turnedColor = { id: 0 };
	turnedResolve = { id: 0 };
	turnedDepth = { id: 0 };
	turnedColorView = { id: 0 };
	turnedResolveView = { id: 0 };
	turnedDepthView = { id: 0 };
	turnedSamples = 0;
	screenTurn = 0;
	cubeImages.length = 0;
	arrayImages.length = 0;
	dataImages.length = 0;
	uniformRingBytes = UNIFORM_RING_FIRST_BYTES;
	uniformRing = makeUniformRing(uniformRingBytes);
	uniformCursor = 0;
	uniformSlotRings = [0, 0, 0, 0, 0, 0, 0, 0];
	retiredUniformRings.length = 0;
	retiredUniformGroups.length = 0;
	uniformStamps = [0, 0, 0, 0, 0, 0, 0, 0];
	encoder = { id: 0 };
	pass = { id: 0 };
	openPass = PassState.None;
	passViews = [0, 0, 0, 0, 0];
	current = -1;
	resetStats();
	bindStats = { groupsMade: 0 };
	featureSetup(device);
	timerBuild(device);
	if (everSetUp) { generation++; }
	everSetUp = true;
}

export function doorShutdown(): void {
	if (device.id == 0) { return; }
	device.destroy();
	device = { id: 0, queue: { id: 0 } };
	featureSetup(device);
	resetStats();
}

// sokol's sg_frame_stats, the members frameClock.ms reads: counted through a frame and handed
// over at commit as the previous frame's (sokol_gfx.h _sg_update_stats). The first
// DOOR_STAT_PER_FRAME_COUNT are those per-frame counts; the DOOR_STAT_RESIDENT_* after them are
// the bytes alive now, never reset per frame, and read live rather than from the previous frame.
export const DOOR_STAT_DRAWS: int32 = 0;
export const DOOR_STAT_PIPELINES: int32 = 1;
export const DOOR_STAT_PASSES: int32 = 2;
export const DOOR_STAT_BUFFER_BYTES: int32 = 3;
export const DOOR_STAT_IMAGE_BYTES: int32 = 4;
export const DOOR_STAT_UNIFORM_APPLIES: int32 = 5;
export const DOOR_STAT_UNIFORM_RING_BYTES: int32 = 6;
export const DOOR_STAT_PIPELINE_CHANGES: int32 = 7;
export const DOOR_STAT_PER_FRAME_COUNT: int32 = 8;
export const DOOR_STAT_RESIDENT_BUFFER_BYTES: int32 = 8;
export const DOOR_STAT_RESIDENT_IMAGE_BYTES: int32 = 9;
export const DOOR_STAT_RESIDENT_TARGET_BYTES: int32 = 10;
export const DOOR_STAT_COUNT: int32 = 11;

let frameStats: int64[DOOR_STAT_COUNT] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
let lastFrameStats: int64[DOOR_STAT_COUNT] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

export function doorFrameStat(which: int32): int64 {
	if (which < 0 || which >= DOOR_STAT_COUNT) {
		stop("no frame stat " + String(which) + ", the door counts " + String(DOOR_STAT_COUNT));
	}
	return which < DOOR_STAT_PER_FRAME_COUNT ? lastFrameStats[which] : frameStats[which];
}

export struct DoorBindStats {
	groupsMade: int64;
	bindCalls: int64;
}

let bindStats: DoorBindStats = { groupsMade: 0 };

export function doorBindStats(): DoorBindStats { return bindStats; }

function endFrameStats(): void {
	lastFrameStats = frameStats;
	for (let i = 0; i < DOOR_STAT_PER_FRAME_COUNT; i++) { frameStats[i] = 0; }
}

struct ResidentBuffer { id: uint32; bytes: int64; }
struct ResidentTexture { id: uint32; bytes: int64; stat: int32; }

let residentBuffers: Vec<ResidentBuffer> = [];
let residentTextures: Vec<ResidentTexture> = [];

// A device is gone with everything it made, so the ids and bytes of the old one go with it.
function resetStats(): void {
	residentBuffers.length = 0;
	residentTextures.length = 0;
	for (let i = 0; i < DOOR_STAT_COUNT; i++) {
		frameStats[i] = 0;
		lastFrameStats[i] = 0;
	}
}

export function trackBuffer(id: uint32, bytes: int64): void {
	for (let i = 0; i < residentBuffers.length; i++) {
		if (residentBuffers[i].id == id) { stop("buffer " + String(id) + " is made twice"); }
	}
	residentBuffers.push({ id, bytes });
	frameStats[DOOR_STAT_RESIDENT_BUFFER_BYTES] += bytes;
}

export function untrackBuffer(id: uint32): void {
	for (let i = 0; i < residentBuffers.length; i++) {
		if (residentBuffers[i].id == id) {
			frameStats[DOOR_STAT_RESIDENT_BUFFER_BYTES] -= residentBuffers[i].bytes;
			residentBuffers.splice(i, 1);
			return;
		}
	}
	stop("destroy of buffer " + String(id) + ", which the door did not make or already destroyed");
}

export function trackTexture(id: uint32, bytes: int64, target: boolean): void {
	for (let i = 0; i < residentTextures.length; i++) {
		if (residentTextures[i].id == id) { stop("image " + String(id) + " is made twice"); }
	}
	const stat = target ? DOOR_STAT_RESIDENT_TARGET_BYTES : DOOR_STAT_RESIDENT_IMAGE_BYTES;
	residentTextures.push({ id, bytes, stat });
	frameStats[stat] += bytes;
}

export function untrackTexture(id: uint32): void {
	for (let i = 0; i < residentTextures.length; i++) {
		if (residentTextures[i].id == id) {
			frameStats[residentTextures[i].stat] -= residentTextures[i].bytes;
			residentTextures.splice(i, 1);
			return;
		}
	}
	stop("destroy of image " + String(id) + ", which the door did not make or already destroyed");
}

export function texelBytes(format: GPUTextureFormat): int64 {
	if (format == "rgba8unorm" || format == "bgra8unorm" || format == "depth32float" ||
		format == "depth24plus-stencil8") { return 4; }
	if (format == "rgba16float" || format == "rg32float") { return 8; }
	if (format == "r8unorm") { return 1; }
	if (format == "r16float") { return 2; }
	if (format == "rg16float" || format == "r32float" || format == "rgb10a2unorm" ||
		format == "rg11b10ufloat") { return 4; }
	if (format == "rgba32float" || format == "rgba32uint") { return 16; }
	if (isCompressedFormat(format)) { stop("a texel of " + format + " has no whole number of bytes"); }
	stop("no texel size for texture format " + format);
}

// The bytes of every mip level of every layer; depth24plus-stencil8 counts its nominal 4 bytes,
// the backend picks the real layout.
export function textureBytes(format: GPUTextureFormat, size: GPUExtent3D, levels: int32): int64 {
	if (isCompressedFormat(format)) {
		return blockChainBytes(format, size.width, size.height, levels) * (size.depthOrArrayLayers as int64);
	}
	let texels: int64 = 0;
	for (let level = 0; level < levels; level++) {
		texels += (mipSide(size.width, level) as int64) * (mipSide(size.height, level) as int64) *
			(size.depthOrArrayLayers as int64);
	}
	return texels * texelBytes(format);
}

function makeTexture(descriptor: GPUTextureDescriptor, target: boolean): GPUTexture {
	const texture = device.createTexture(descriptor);
	if (texture.id != 0) {
		const levels = descriptor.mipLevelCount == 0 ? 1 : descriptor.mipLevelCount;
		trackTexture(texture.id, textureBytes(descriptor.format, descriptor.size, levels), target);
	}
	return texture;
}

function makeBuffer(descriptor: GPUBufferDescriptor): GPUBuffer {
	const buffer = device.createBuffer(descriptor);
	if (buffer.id != 0) { trackBuffer(buffer.id, descriptor.size); }
	return buffer;
}

export function doorValid(): int32 { return device.id != 0 ? 1 : 0; }

export function doorContextGeneration(): int32 { return generation; }

// ---- registries ----

export struct DoorAttribute {
	location: int32;
	format: GPUVertexFormat;
	buffer: int32;
}

function formatBytes(format: GPUVertexFormat): int32 {
	return match (format) {
		"float32" | "unorm8x4" | "uint32" => 4,
		"float32x2" => 8,
		"float32x3" => 12,
		"float32x4" => 16,
		_ => { stop("vertex format " + format + " has no size"); },
	};
}

// Attributes packed in order per buffer and each stride their sum, as sokol fills a layout whose
// offsets are all zero (_sg_pipeline_desc_defaults).
export function doorLayout(
	attributes: Readonly<Span<DoorAttribute>>,
	steps: Readonly<Span<GPUVertexStepMode>>,
): DoorLayout {
	let layout: DoorLayout = {};
	let counts: int32[GPU_MAX_VERTEX_BUFFERS] = [0, 0];
	for (const attribute of attributes) {
		if (attribute.buffer < 0 || attribute.buffer >= GPU_MAX_VERTEX_BUFFERS) {
			stop("attribute " + String(attribute.location) + " names vertex buffer " +
				String(attribute.buffer));
		}
		const buffer = attribute.buffer;
		layout.buffers[buffer].attributes[counts[buffer]] = {
			format: attribute.format,
			offset: layout.buffers[buffer].arrayStride,
			shaderLocation: attribute.location,
		};
		layout.buffers[buffer].arrayStride += formatBytes(attribute.format);
		counts[buffer]++;
	}
	for (let b = 0; b < steps.length && b < GPU_MAX_VERTEX_BUFFERS; b++) {
		layout.buffers[b].stepMode = steps[b];
	}
	return layout;
}

export function doorRegisterLayouts(entries: Readonly<Span<DoorLayout>>): int32 {
	const base = layouts.length as int32;
	for (const entry of entries) { layouts.push(entry); }
	return base;
}

// `source(i)` builds the module of program i for i in 0..layoutIds.length; its masks are read from
// that module at the program's first use, so a program no pipeline asks for is never built.
export function doorRegisterPrograms(
	source: (index: int32) => GPUShaderModuleDescriptor,
	layoutIds: Readonly<Span<int32>>,
): int32 {
	return doorRegisterReflectedPrograms(source, source, layoutIds);
}

// As doorRegisterPrograms, with the masks read from `reflection(i)`, whose bindings are those of
// `source(i)` with no stage built, so a material made before its first draw builds no program.
export function doorRegisterReflectedPrograms(
	source: (index: int32) => GPUShaderModuleDescriptor,
	reflection: (index: int32) => GPUShaderModuleDescriptor,
	layoutIds: Readonly<Span<int32>>,
): int32 {
	const base = programs.length as int32;
	for (let i = 0; i < layoutIds.length; i++) {
		programs.push({
			source,
			reflection,
			index: i as int32,
			layout: layoutIds[i],
			derived: false,
			uniformMask: 0,
			uniformBytes: [0, 0, 0, 0, 0, 0, 0, 0],
			textureMask: 0,
			samplerMask: 0,
			storageMask: 0,
		});
	}
	return base;
}

function deriveProgram(program: int32): void {
	const record = programs[program];
	const reflected = record.reflection(record.index);
	let uniformMask: uint32 = 0;
	let textureMask: uint32 = 0;
	let samplerMask: uint32 = 0;
	let storageMask: uint32 = 0;
	let bytes: int32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
	for (const binding of reflected.bindings) {
		if (binding.kind == "uniform") {
			uniformMask |= (1 as uint32) << (binding.binding as uint32);
			bytes[binding.binding] = binding.size;
		} else if (binding.kind == "texture") {
			textureMask |= (1 as uint32) << (binding.binding as uint32);
		} else if (binding.kind == "sampler" && binding.binding != DUMMY_SAMPLER_BINDING) {
			const slot = binding.binding - SAMPLER_BINDING_BASE;
			samplerMask |= (1 as uint32) << (slot as uint32);
		} else if (binding.kind == "storage-buffer") {
			if (binding.binding < 0 || binding.binding >= VIEW_SLOTS) {
				stop(`program ${record.index} reads a storage buffer at binding ${binding.binding}; ` +
					`the door takes slots 0..${VIEW_SLOTS - 1}`);
			}
			storageMask |= (1 as uint32) << (binding.binding as uint32);
		}
	}
	programs[program] = {
		...record,
		derived: true,
		uniformMask,
		uniformBytes: bytes,
		textureMask,
		samplerMask,
		storageMask,
	};
}

function programPlace(program: int32): int32 {
	if (program < 0 || program >= (programs.length as int32)) {
		stop("unregistered program id " + String(program));
	}
	if (!programs[program].derived) { deriveProgram(program); }
	return program;
}

function layoutAt(layout: int32): DoorLayout {
	if (layout < 0 || layout >= (layouts.length as int32)) {
		stop("unregistered layout id " + String(layout));
	}
	return layouts[layout];
}

export function doorProgramCount(): int32 { return programs.length as int32; }
export function doorLayoutCount(): int32 { return layouts.length as int32; }
export function doorProgramLayout(program: int32): int32 { return programs[programPlace(program)].layout; }
export function doorUniformSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].uniformMask;
}
export function doorTextureSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].textureMask;
}
export function doorSamplerSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].samplerMask;
}
export function doorStorageSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].storageMask;
}

export function doorUniformBlockBytes(program: int32, slot: int32): int32 {
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { return 0; }
	return programs[programPlace(program)].uniformBytes[slot];
}

function formatFloats(format: GPUVertexFormat): int32 {
	return match (format) {
		"float32x2" => 2,
		"float32x3" => 3,
		"float32x4" => 4,
		_ => -1,
	};
}

export function doorLayoutFloats(layout: int32, buffer: int32): int32 {
	const state = layoutAt(layout).buffers[buffer];
	let floats = 0;
	for (const attribute of state.attributes) {
		if (attribute.format == null) { continue; }
		const size = formatFloats(attribute.format);
		if (size < 0) { return -1; }
		floats += size;
	}
	return floats;
}

export function doorLayoutPerInstance(layout: int32, buffer: int32): int32 {
	if (buffer < 0 || buffer >= GPU_MAX_VERTEX_BUFFERS) { return 0; }
	return layoutAt(layout).buffers[buffer].stepMode == "instance" ? 1 : 0;
}

// ---- resources ----

@noinline export function doorMakeShader(program: int32): uint32 {
	const record = programs[programPlace(program)];
	const module = device.createShaderModule(record.source(record.index));
	if (module.id == 0) { return 0; }
	shaders.push({ module, program });
	return module.id;
}

function shaderProgram(shader: uint32): int32 {
	for (const record of shaders) {
		if (record.module.id == shader) { return record.program; }
	}
	stop("pipeline names shader " + String(shader) + ", which the door did not make");
}

const CULL_MODES: GPUCullMode[3] = ["none", "back", "front"];
const COMPARE_FUNCTIONS: GPUCompareFunction[8] = [
	"always",
	"never",
	"equal",
	"not-equal",
	"greater",
	"greater-equal",
	"less",
	"less-equal",
];
// A pipeline with no stencil keeps the stencil as it is: Always, with every operation Keep.
const KEEP_STENCIL_FACE: StencilFace = {
	compare: Compare.Always,
	failOp: StencilOp.Keep,
	depthFailOp: StencilOp.Keep,
	passOp: StencilOp.Keep,
};
// StencilOp in its order.
const STENCIL_OPERATIONS: GPUStencilOperation[8] = [
	"keep",
	"zero",
	"replace",
	"invert",
	"increment-clamp",
	"decrement-clamp",
	"increment-wrap",
	"decrement-wrap",
];
const BLEND_FACTORS: GPUBlendFactor[10] = [
	"one",
	"zero",
	"src-alpha",
	"src",
	"dst-alpha",
	"dst",
	"one-minus-src-alpha",
	"one-minus-src",
	"one-minus-dst-alpha",
	"one-minus-dst",
];
const ALPHA_BLEND_FACTORS: GPUBlendFactor[10] = [
	"one",
	"zero",
	"src-alpha",
	"src-alpha",
	"dst-alpha",
	"dst-alpha",
	"one-minus-src-alpha",
	"one-minus-src-alpha",
	"one-minus-dst-alpha",
	"one-minus-dst-alpha",
];
const BLEND_OPERATIONS: GPUBlendOperation[5] = [
	"add",
	"subtract",
	"reverse-subtract",
	"min",
	"max",
];
const FILTERS: GPUFilterMode[2] = ["nearest", "linear"];
// TextureMipFilter None, Nearest, Linear: None is a nearest mip filter whose lod range the caller
// ends at level 0, as on sokol.
const MIP_FILTERS: GPUMipmapFilterMode[3] = ["nearest", "nearest", "linear"];
const WRAPS: GPUAddressMode[3] = ["clamp-to-edge", "repeat", "mirror-repeat"];

// WebGPU has no DontCare load: it clears.
const LOAD_OPS: GPULoadOp[3] = ["clear", "load", "clear"];
const STORE_OPS: GPUStoreOp[2] = ["store", "discard"];

function isDepthFormat(format: PixelFormat): boolean {
	return format == PixelFormat.Depth || format == PixelFormat.DepthStencil;
}

// "" when a pipeline with or without a stencil can draw to a depth attachment of this format.
export function stencilTargetRefusal(stencil: boolean, depth: PixelFormat): string {
	if (!stencil || depth == PixelFormat.DepthStencil) { return ""; }
	return "a stencil on a " + depth.toString() + " target, which has no stencil bits; " +
		"DepthStencil does";
}

function stencilFaceOf(face: StencilFace): GPUStencilFaceState {
	return {
		compare: COMPARE_FUNCTIONS[face.compare as int32],
		failOp: STENCIL_OPERATIONS[face.failOp as int32],
		depthFailOp: STENCIL_OPERATIONS[face.depthFailOp as int32],
		passOp: STENCIL_OPERATIONS[face.passOp as int32],
	};
}

function textureFormatOf(format: PixelFormat): GPUTextureFormat {
	if (format == PixelFormat.Rgba8) { return "rgba8unorm"; }
	if (format == PixelFormat.Depth) { return "depth32float"; }
	if (format == PixelFormat.Bgra8) { return "bgra8unorm"; }
	if (format == PixelFormat.DepthStencil) { return "depth24plus-stencil8"; }
	if (format == PixelFormat.Rgba16f) { return "rgba16float"; }
	if (format == PixelFormat.R8) { return "r8unorm"; }
	if (format == PixelFormat.Rgba32f) { return "rgba32float"; }
	if (format == PixelFormat.Rgba32ui) { return "rgba32uint"; }
	if (format == PixelFormat.R16f) { return "r16float"; }
	if (format == PixelFormat.R32f) { return "r32float"; }
	if (format == PixelFormat.Rg16f) { return "rg16float"; }
	if (format == PixelFormat.Rg32f) { return "rg32float"; }
	if (format == PixelFormat.Rgb10a2) { return "rgb10a2unorm"; }
	if (format == PixelFormat.Rg11b10) { return "rg11b10ufloat"; }
	if (format == PixelFormat.Bc1) { return "bc1-rgba-unorm"; }
	if (format == PixelFormat.Bc3) { return "bc3-rgba-unorm"; }
	if (format == PixelFormat.Bc4) { return "bc4-r-unorm"; }
	if (format == PixelFormat.Bc5) { return "bc5-rg-unorm"; }
	if (format == PixelFormat.Bc7) { return "bc7-rgba-unorm"; }
	if (format == PixelFormat.Etc2Rgb8) { return "etc2-rgb8unorm"; }
	if (format == PixelFormat.Etc2Rgba8) { return "etc2-rgba8unorm"; }
	if (format == PixelFormat.EacR11) { return "eac-r11unorm"; }
	if (format == PixelFormat.EacRg11) { return "eac-rg11unorm"; }
	if (format == PixelFormat.Astc4x4) { return "astc-4x4-unorm"; }
	stop("PixelFormat " + format.toString() + " names no texture format");
}

function colorTextureFormat(format: PixelFormat): GPUTextureFormat {
	if (format == PixelFormat.Default) { return device.getCanvasConfiguration().format; }
	return textureFormatOf(format);
}

function depthTextureFormat(format: PixelFormat): GPUTextureFormat {
	if (format == PixelFormat.Default) {
		const depthFormat = device.getCanvasConfiguration().depthFormat;
		if (depthFormat == null) { stop("the canvas has no depth format"); }
		return depthFormat;
	}
	return textureFormatOf(format);
}

function colorFormatAt(targets: TargetLayout, index: int32): PixelFormat {
	return match (index) {
		0 => targets.color0,
		1 => targets.color1,
		2 => targets.color2,
		_ => targets.color3,
	};
}

@noinline export function doorMakePipeline(description: PipelineDescriptor): uint32 {
	const program = shaderProgram(description.shader);
	const reflected = programs[programPlace(program)];
	const layout = layoutAt(description.layout);
	const state = description.state;
	const srcColor = BLEND_FACTORS[state.blendSource as int32];
	const dstColor = BLEND_FACTORS[state.blendDestination as int32];
	const srcAlpha = ALPHA_BLEND_FACTORS[state.blendAlphaSource as int32];
	const dstAlpha = ALPHA_BLEND_FACTORS[state.blendAlphaDestination as int32];
	const opColor = BLEND_OPERATIONS[state.blendOperation as int32];
	const opAlpha = BLEND_OPERATIONS[state.blendAlphaOperation as int32];
	const writeMask = (state.colorMask as uint32) as int32;
	const depthFormat = description.targets.depth;
	const stencil: Stencil | null = state.stencil;
	const stencilRefusal = stencilTargetRefusal(
		stencil != null,
		depthFormat == PixelFormat.Default ? doorEnvironmentDepthFormat() : depthFormat,
	);
	if (stencilRefusal != "") { stop("makePipeline: " + stencilRefusal); }
	if (state.depthClamp) { requireFeature(Feature.DepthClipControl, "makePipeline with depthClamp"); }
	if (state.wireframe) { requireFeature(Feature.PolygonModeLine, "makePipeline with wireframe"); }
	const indexType = description.indexType;
	const module: GPUShaderModule = { id: description.shader };
	let descriptor = {
		label: "makePipeline",
		vertex: { module, buffers: layout.buffers },
		primitive: {
			topology: "triangle-list",
			frontFace: "ccw",
			cullMode: CULL_MODES[state.culling as int32],
			unclippedDepth: state.depthClamp,
			polygonMode: state.wireframe ? "line" : "fill",
		},
		multisample: { count: description.targets.sampleCount },
		fragment: { module },
	} as GPURenderPipelineDescriptor;
	if (depthFormat != PixelFormat.None) {
		descriptor.depthStencil = {
			format: depthTextureFormat(depthFormat),
			depthWriteEnabled: state.depthWrite,
			depthCompare: COMPARE_FUNCTIONS[state.depthTest as int32],
			depthBias: state.depthBias,
			depthBiasSlopeScale: state.depthSlope,
			stencilFront: stencilFaceOf(KEEP_STENCIL_FACE),
			stencilBack: stencilFaceOf(KEEP_STENCIL_FACE),
		};
		if (stencil != null) {
			descriptor.depthStencil.stencilFront = stencilFaceOf(stencil.front);
			descriptor.depthStencil.stencilBack = stencilFaceOf(stencil.back);
			descriptor.depthStencil.stencilReadMask = stencil.readMask as uint32;
			descriptor.depthStencil.stencilWriteMask = stencil.writeMask as uint32;
		}
	}
	for (let i = 0; i < DOOR_MAX_COLOR_ATTACHMENTS; i++) {
		const format = colorFormatAt(description.targets, i);
		if (format == PixelFormat.None) { break; }
		descriptor.fragment.targets[i] = {
			format: colorTextureFormat(format),
			blendEnabled: state.blends(),
			blend: {
				color: { operation: opColor, srcFactor: srcColor, dstFactor: dstColor },
				alpha: { operation: opAlpha, srcFactor: srcAlpha, dstFactor: dstAlpha },
			},
			writeMask,
		};
	}
	const pipeline = device.createRenderPipeline(descriptor);
	if (pipeline.id == 0) { return 0; }
	let uniformGroup: GPUBindGroup = { id: 0 };
	if (reflected.uniformMask != 0) {
		uniformGroup = doorUniformGroup(
			pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP),
			reflected.uniformMask,
			reflected.uniformBytes,
		);
	}
	pipelines.push({
		uniformBytes: reflected.uniformBytes,
		groupRing: uniformRing.id,
		pipeline,
		indexFormat: indexType == IndexType.Uint32 ? "uint32" : "uint16",
		indexed: indexType != IndexType.None,
		uniformMask: reflected.uniformMask,
		textureMask: reflected.textureMask,
		samplerMask: reflected.samplerMask,
		storageMask: reflected.storageMask,
		uniformGroup,
		stenciled: stencil != null,
	});
	setPipelineSlot(pipeline.id, (pipelines.length - 1) as int32);
	return pipeline.id;
}

function setPipelineSlot(pipeline: uint32, index: int32): void {
	const slot = slotOf(pipeline);
	while (pipelineSlots.length <= slot) { pipelineSlots.push(0); }
	pipelineSlots[slot] = index + 1;
}

function pipelineIndex(pipeline: uint32): int32 {
	if (current >= 0 && pipelines[current].pipeline.id == pipeline) { return current; }
	const slot = slotOf(pipeline);
	if (slot < pipelineSlots.length && pipelineSlots[slot] != 0) {
		const index = pipelineSlots[slot] - 1;
		if (pipelines[index].pipeline.id == pipeline) { return index; }
	}
	stop("apply of pipeline " + String(pipeline) + ", which the door did not make");
}

function texture2dSize(width: int32, height: int32): GPUExtent3D {
	return { width, height, depthOrArrayLayers: 1 };
}

// The usage of an image whose levels past the first are drawn after its upload.
function imageUsage(levels: int32): int32 {
	const sampled = GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST;
	return levels > 1
		? sampled | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC
		: sampled;
}

export function doorMakeImage(
	rgba: Readonly<Span<uint32>>, width: int32, height: int32, levels: int32 = 1,
): uint32 {
	if (width <= 0 || height <= 0 || rgba.length != (width as int64) * (height as int64)) {
		return 0;
	}
	const texture = makeTexture({
		label: "makeImage",
		size: texture2dSize(width, height),
		format: "rgba8unorm",
		usage: imageUsage(levels),
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	device.queue.writeTexture(
		{ texture },
		rgba,
		{ offset: 0, bytesPerRow: width * 4, rowsPerImage: height },
		texture2dSize(width, height),
	);
	return texture.id;
}

when (emcc && !voidDummy) {
	import { copyExternalImageToTexture } from "../webgpu/device.ms";

	export function doorMakeExternalImage(
		externalImage: int32, width: int32, height: int32, levels: int32 = 1,
	): uint32 {
		if (width <= 0 || height <= 0) { return 0; }
		const texture = makeTexture({
			label: "makeExternalImage",
			size: texture2dSize(width, height),
			format: "rgba8unorm",
			usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC |
				GPUTextureUsage.RENDER_ATTACHMENT,
			sampleCount: 1,
			mipLevelCount: levels,
		}, false);
		if (texture.id == 0) { return 0; }
		device.queue.copyExternalImageToTexture(
			{ id: externalImage },
			{ texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
			texture2dSize(width, height),
		);
		return texture.id;
	}
}

export function fullMipChain(largest: int32): int32 {
	let levels = 1;
	for (let size = largest; size > 1; size = size / 2) { levels++; }
	return levels;
}

export function mipSide(size: int32, level: int32): int32 {
	return Math.max(1, size >> level);
}

export function doorMakeImageMips(
	rgba: Readonly<Span<uint32>>, width: int32, height: int32, levels: int32,
): uint32 {
	if (width <= 0 || height <= 0 || levels < 1) { return 0; }
	if (levels != 1 && levels != fullMipChain(width > height ? width : height)) { return 0; }
	let words: int64 = 0;
	for (let level = 0; level < levels; level++) {
		words += (mipSide(width, level) as int64) * (mipSide(height, level) as int64);
	}
	if (rgba.length != words) { return 0; }
	const texture = makeTexture({
		label: "makeImageMips",
		size: texture2dSize(width, height),
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	let offset: int64 = 0;
	for (let level = 0; level < levels; level++) {
		const w = mipSide(width, level);
		const h = mipSide(height, level);
		device.queue.writeTexture(
			{ texture, mipLevel: level },
			rgba,
			{ offset: offset * 4, bytesPerRow: w * 4, rowsPerImage: h },
			texture2dSize(w, h),
		);
		offset += (w as int64) * (h as int64);
	}
	return texture.id;
}

function blockLevelBytes(facts: TextureFormatFacts, width: int32, height: int32): int64 {
	const columns: int32 = alignedToBlock(width, facts.blockSide) / facts.blockSide;
	const rows: int32 = alignedToBlock(height, facts.blockSide) / facts.blockSide;
	return (columns as int64) * (rows as int64) * (facts.blockBytes as int64);
}

function blockChainBytes(format: string, width: int32, height: int32, levels: int32): int64 {
	const facts = textureFormatFacts(format, "texture format", "door");
	let bytes: int64 = 0;
	for (let level = 0; level < levels; level++) {
		bytes += blockLevelBytes(facts, mipSide(width, level), mipSide(height, level));
	}
	return bytes;
}

// Whether the device samples this compressed format: ETC2 and ASTC are asked apart, so one is on
// where Feature.TextureCompressionEtc2Astc, which wants both, is off.
export function blockFormatOn(format: PixelFormat): boolean {
	const needed = compressionFeature(textureFormatOf(format));
	return needed != null && device.features().has(needed);
}

// The bytes `levels` of a compressed image take, back to back from level 0, or -1 when the size is
// not whole blocks or the chain has no such count of levels.
export function blockImageBytes(
	format: PixelFormat, width: int32, height: int32, levels: int32,
): int64 {
	const name = textureFormatOf(format);
	if (!isCompressedFormat(name)) { stop(name + " is not a compressed format"); }
	const side: int32 = textureFormatFacts(name, "texture format", "door").blockSide;
	if (width <= 0 || height <= 0 || width % side != 0 || height % side != 0) { return -1; }
	if (levels < 1 || levels > fullMipChain(Math.max(width, height))) { return -1; }
	return blockChainBytes(name, width, height, levels);
}

export function doorMakeBlockImage(
	blocks: Readonly<Span<uint8>>, width: int32, height: int32, levels: int32, format: PixelFormat,
): uint32 {
	const bytes: int64 = blockImageBytes(format, width, height, levels);
	if (bytes < 0 || (blocks.length as int64) != bytes) { return 0; }
	const name = textureFormatOf(format);
	const facts = textureFormatFacts(name, "texture format", "door");
	const texture = makeTexture({
		label: "makeBlockImage",
		size: texture2dSize(width, height),
		format: name,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	let offset: int64 = 0;
	for (let level = 0; level < levels; level++) {
		const w: int32 = alignedToBlock(mipSide(width, level), facts.blockSide);
		const h: int32 = alignedToBlock(mipSide(height, level), facts.blockSide);
		device.queue.writeTexture(
			{ texture, mipLevel: level },
			blocks,
			{
				offset: offset, bytesPerRow: w / facts.blockSide * facts.blockBytes,
				rowsPerImage: h / facts.blockSide,
			},
			texture2dSize(w, h),
		);
		offset += blockLevelBytes(facts, w, h);
	}
	return texture.id;
}

function cubeSize(size: int32): GPUExtent3D {
	return { width: size, height: size, depthOrArrayLayers: CUBE_FACES };
}

export function doorMakeCubeImage(rgba: Readonly<Span<uint32>>, size: int32): uint32 {
	const texels = (size as int64) * (size as int64) * (CUBE_FACES as int64);
	if (size <= 0 || rgba.length != texels) { return 0; }
	const texture = makeTexture({
		label: "makeCubeImage",
		size: cubeSize(size),
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
	}, false);
	if (texture.id == 0) { return 0; }
	device.queue.writeTexture(
		{ texture },
		rgba,
		{ offset: 0, bytesPerRow: size * 4, rowsPerImage: size },
		cubeSize(size),
	);
	cubeImages.push(texture.id);
	return texture.id;
}

// A colour target in a format the device cannot render to is a caller error with a query to ask
// first (formatRenderable), so it stops naming the format; GLES3 and WebGL2 render to the float
// formats only with EXT_color_buffer_float, which isRenderable already folds in.
function requireRenderable(call: string, format: PixelFormat): void {
	if (format == PixelFormat.Default || isDepthFormat(format)) { return; }
	const name = textureFormatOf(format);
	if (!device.isRenderable(name)) {
		stop(call + " of " + format.toString() + " (" + name + "), which this device cannot render to");
	}
}

export function doorMakeCubeTargetImage(size: int32, levels: int32, format: int32): uint32 {
	const pixelFormat = format as PixelFormat;
	if (size <= 0 || levels < 1 || levels > fullMipChain(size) || isDepthFormat(pixelFormat)) {
		return 0;
	}
	requireRenderable("makeCubeTargetImage", pixelFormat);
	const texture = makeTexture({
		label: "makeCubeTargetImage",
		size: cubeSize(size),
		format: colorTextureFormat(pixelFormat),
		usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING |
			GPUTextureUsage.COPY_SRC,
		sampleCount: 1,
		mipLevelCount: levels,
	}, true);
	if (texture.id == 0) { return 0; }
	cubeImages.push(texture.id);
	return texture.id;
}

export function doorMakeCubeAttachmentView(image: uint32, face: int32, level: int32): uint32 {
	if (face < 0 || face >= CUBE_FACES || level < 0) { return 0; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeCubeAttachmentView",
		dimension: "2d",
		baseMipLevel: level,
		mipLevelCount: 1,
		baseArrayLayer: face,
		arrayLayerCount: 1,
	}).id;
}

export function doorMakeTargetImage(width: int32, height: int32, format: int32): uint32 {
	if (width <= 0 || height <= 0) { return 0; }
	const pixelFormat = format as PixelFormat;
	requireRenderable("makeTargetImage", pixelFormat);
	return makeTexture({
		label: isDepthFormat(pixelFormat) ? "makeTargetImage depth" : "makeTargetImage color",
		size: texture2dSize(width, height),
		format: isDepthFormat(pixelFormat)
			? depthTextureFormat(pixelFormat)
			: colorTextureFormat(pixelFormat),
		usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING |
			GPUTextureUsage.COPY_SRC,
		sampleCount: 1,
	}, true).id;
}

function isDataFormat(format: PixelFormat): boolean {
	return format == PixelFormat.Rgba32f || format == PixelFormat.Rgba32ui;
}

export function doorMakeDataImage(width: int32, height: int32, format: int32): uint32 {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || !isDataFormat(pixelFormat)) { return 0; }
	const texture = makeTexture({
		label: "makeDataImage",
		size: texture2dSize(width, height),
		format: textureFormatOf(pixelFormat),
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
	}, false);
	if (texture.id == 0) { return 0; }
	dataImages.push({ id: texture.id, width, height, format: pixelFormat });
	return texture.id;
}

function updateDataImage<T>(image: uint32, data: Readonly<Span<T>>, format: PixelFormat): int32 {
	for (const d of dataImages) {
		if (d.id != image) { continue; }
		if (d.format != format || data.length != (d.width as int64) * (d.height as int64) * 4) {
			return 0;
		}
		device.queue.writeTexture(
			{ texture: { id: image } },
			data,
			{ offset: 0, bytesPerRow: d.width * 16, rowsPerImage: d.height },
			texture2dSize(d.width, d.height),
		);
		return 1;
	}
	return 0;
}

export function doorUpdateDataFloats(image: uint32, data: Readonly<Span<float32>>): int32 {
	return updateDataImage(image, data, PixelFormat.Rgba32f);
}

export function doorUpdateDataWords(image: uint32, data: Readonly<Span<uint32>>): int32 {
	return updateDataImage(image, data, PixelFormat.Rgba32ui);
}

export function doorMakeArrayTargetImage(size: int32, layers: int32, format: int32): uint32 {
	const pixelFormat = format as PixelFormat;
	if (size <= 0 || layers < 1 || !isDepthFormat(pixelFormat)) { return 0; }
	const texture = makeTexture({
		label: "makeArrayTargetImage",
		size: { width: size, height: size, depthOrArrayLayers: layers },
		format: depthTextureFormat(pixelFormat),
		usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING,
		sampleCount: 1,
		textureBindingViewDimension: "2d-array",
	}, true);
	if (texture.id == 0) { return 0; }
	arrayImages.push(texture.id);
	return texture.id;
}

function layerBytes(width: int32, height: int32, depth: int32, format: GPUTextureFormat): int64 {
	return (width as int64) * (height as int64) * (depth as int64) * texelBytes(format);
}

// Layers of one size uploaded as a 2d-array image, sampled as texture_2d_array. `data` is every
// layer's rows, layer 0 first, tightly packed in `format`'s texels; 0 when it is not exactly that.
export function doorMakeArrayImage<T>(
	width: int32, height: int32, layers: int32, format: int32, data: Readonly<Span<T>>,
): uint32 {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || layers < 1 || isDepthFormat(pixelFormat)) { return 0; }
	const textureFormat = textureFormatOf(pixelFormat);
	if ((data.length as int64) * (sizeof(T) as int64) != layerBytes(width, height, layers, textureFormat)) {
		return 0;
	}
	const size: GPUExtent3D = { width, height, depthOrArrayLayers: layers };
	const texture = makeTexture({
		label: "makeArrayImage",
		size,
		format: textureFormat,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		textureBindingViewDimension: "2d-array",
	}, false);
	if (texture.id == 0) { return 0; }
	device.queue.writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow: width * (texelBytes(textureFormat) as int32), rowsPerImage: height },
		size,
	);
	arrayImages.push(texture.id);
	return texture.id;
}

// A width x height x depth volume uploaded as a 3d image, sampled as texture_3d; `data` is slice 0
// first, tightly packed. Only sampling is exposed: a 3d slice as a render attachment is refused by
// name on Vulkan (vulkan/pass.ms), so no volume target exists to differ per backend.
export function doorMakeVolumeImage<T>(
	width: int32, height: int32, depth: int32, format: int32, data: Readonly<Span<T>>,
): uint32 {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || depth < 1 || isDepthFormat(pixelFormat)) { return 0; }
	const textureFormat = textureFormatOf(pixelFormat);
	if ((data.length as int64) * (sizeof(T) as int64) != layerBytes(width, height, depth, textureFormat)) {
		return 0;
	}
	const size: GPUExtent3D = { width, height, depthOrArrayLayers: depth };
	const texture = makeTexture({
		label: "makeVolumeImage",
		size,
		format: textureFormat,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		dimension: "3d",
	}, false);
	if (texture.id == 0) { return 0; }
	device.queue.writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow: width * (texelBytes(textureFormat) as int32), rowsPerImage: height },
		size,
	);
	return texture.id;
}

export function doorMakeArrayAttachmentView(image: uint32, layer: int32): uint32 {
	if (layer < 0) { return 0; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeArrayAttachmentView",
		dimension: "2d",
		baseArrayLayer: layer,
		arrayLayerCount: 1,
	}).id;
}

export function doorMakeLevelView(image: uint32, level: int32): uint32 {
	if (level < 0) { return 0; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeLevelView", dimension: "2d", baseMipLevel: level, mipLevelCount: 1,
	}).id;
}

export function doorMakeTextureView(image: uint32): uint32 {
	const texture: GPUTexture = { id: image };
	if (cubeImages.includes(image)) {
		return texture.createView({ label: "makeTextureView cube", dimension: "cube" }).id;
	}
	if (arrayImages.includes(image)) {
		return texture.createView({ label: "makeTextureView array", dimension: "2d-array" }).id;
	}
	return texture.createView({ label: "makeTextureView" }).id;
}

export function doorMakeSampler(filter: int32, wrap: int32): uint32 {
	const f = FILTERS[filter as FilterMode as int32];
	const w = WRAPS[wrap as Wrap as int32];
	return device.createSampler({
		label: "makeSampler",
		addressModeU: w,
		addressModeV: w,
		magFilter: f,
		minFilter: f,
	}).id;
}

export function doorMakeComparisonSampler(filter: int32, wrap: int32): uint32 {
	const f = FILTERS[filter as FilterMode as int32];
	const w = WRAPS[wrap as Wrap as int32];
	return device.createSampler({
		label: "makeComparisonSampler",
		addressModeU: w,
		addressModeV: w,
		magFilter: f,
		minFilter: f,
		compare: "less-equal",
	}).id;
}

export function doorAnisotropyPortable(): int32 {
	const backend: string = device.getAdapterInfo().backend;
	return backend == "glcore" || backend == "gles3" ? 0 : 1;
}

export function doorMakeSamplerEx(
	minFilter: int32, magFilter: int32, mipFilter: int32, wrapU: int32, wrapV: int32,
	minLod: float32, maxLod: float32, maxAnisotropy: int32,
): uint32 {
	if (minFilter < 0 || minFilter >= 2 || magFilter < 0 || magFilter >= 2 || mipFilter < 0 ||
		mipFilter >= 3 || wrapU < 0 || wrapU >= 3 || wrapV < 0 || wrapV >= 3) { return 0; }
	if (!(minLod >= 0.0) || !(maxLod > 0.0) || maxLod < minLod) { return 0; }
	if (maxAnisotropy < 1 || maxAnisotropy > 16) { return 0; }
	if (maxAnisotropy > 1 && (doorAnisotropyPortable() == 0 || minFilter != 1 || magFilter != 1 ||
		mipFilter != 2)) { return 0; }
	return device.createSampler({
		label: "makeSamplerEx",
		addressModeU: WRAPS[wrapU],
		addressModeV: WRAPS[wrapV],
		magFilter: FILTERS[magFilter],
		minFilter: FILTERS[minFilter],
		mipmapFilter: MIP_FILTERS[mipFilter],
		lodMinClamp: minLod,
		lodMaxClamp: maxLod,
		maxAnisotropy,
	}).id;
}

export function doorImageAlive(image: uint32): int32 {
	const texture: GPUTexture = { id: image };
	return texture.isAlive() ? 1 : 0;
}

export function doorImageReadThisFrame(image: uint32): int32 {
	const texture: GPUTexture = { id: image };
	return texture.isAlive() && texture.readThisFrame() ? 1 : 0;
}

export function doorViewAlive(view: uint32): int32 {
	const textureView: GPUTextureView = { id: view };
	return textureView.isAlive() ? 1 : 0;
}

export function doorSamplerAlive(sampler: uint32): boolean {
	const handle: GPUSampler = { id: sampler };
	return handle.isAlive();
}

export function doorDestroyShader(shader: uint32): void {
	for (let i = 0; i < shaders.length; i++) {
		if (shaders[i].module.id == shader) {
			shaders[i].module.destroy();
			shaders.splice(i, 1);
			return;
		}
	}
}

export function doorDestroyPipeline(pipeline: uint32): void {
	for (let i = 0; i < pipelines.length; i++) {
		if (pipelines[i].pipeline.id != pipeline) { continue; }
		if (pipelines[i].uniformGroup.id != 0) { pipelines[i].uniformGroup.destroy(); }
		pipelines[i].pipeline.destroy();
		pipelineSlots[slotOf(pipeline)] = 0;
		const last = (pipelines.length - 1) as int32;
		if (i != last) {
			pipelines[i] = pipelines[last];
			setPipelineSlot(pipelines[i].pipeline.id, i as int32);
		}
		pipelines.pop();
		current = -1;
		return;
	}
}

export function doorDestroyImage(image: uint32): void {
	if (image == 0) { return; }
	const cube = cubeImages.indexOf(image);
	if (cube >= 0) { cubeImages.splice(cube, 1); }
	const array = arrayImages.indexOf(image);
	if (array >= 0) { arrayImages.splice(array, 1); }
	const data = dataImages.findIndex((d) => d.id == image);
	if (data >= 0) { dataImages.splice(data, 1); }
	untrackTexture(image);
	applied.valid = false;
	viewClasses.length = 0;
	const texture: GPUTexture = { id: image };
	texture.destroy();
}

export function doorDestroyView(view: uint32): void {
	if (view == 0) { return; }
	const textureView: GPUTextureView = { id: view };
	applied.valid = false;
	const slot = slotOf(view);
	if (slot < viewClasses.length) { viewClasses[slot] = { view: 0, colorAttachment: false }; }
	textureView.destroy();
}

export function doorDestroySampler(sampler: uint32): void {
	if (sampler == 0) { return; }
	const handle: GPUSampler = { id: sampler };
	applied.valid = false;
	handle.destroy();
}

// ---- buffers and textures for the C layers ----

export const DOOR_BUFFER_VERTEX = 1;
export const DOOR_BUFFER_INDEX = 2;
export const DOOR_BUFFER_INDIRECT = 4;
export const DOOR_BUFFER_STORAGE = 8;
export const DOOR_BUFFER_TRANSIENT = 16;

function alignedToFour(bytes: int64): int64 {
	return (bytes + 3) & ~(3 as int64);
}

// `data` empty makes a buffer of `size` bytes to fill later; otherwise the buffer is `data`.
export function doorMakeBuffer(usage: int32, data: Readonly<Span<uint8>>, size: int64): uint32 {
	const bytes = data.length > 0 ? data.length as int64 : size;
	if (bytes <= 0) { return 0; }
	const buffer = makeBuffer({
		label: bufferLabel(usage),
		size: alignedToFour(bytes),
		usage: doorBufferUsage(usage),
		transient: (usage & DOOR_BUFFER_TRANSIENT) != 0,
	});
	if (buffer.id != 0 && data.length > 0) { device.queue.writeBuffer(buffer, 0, data); }
	return buffer.id;
}

export function doorMakeBufferOf<T>(usage: int32, data: Readonly<Span<T>>): uint32 {
	if (data.length == 0) { return 0; }
	const buffer = makeBuffer({
		label: bufferLabel(usage),
		size: alignedToFour((data.length as int64) * (sizeof(T) as int64)),
		usage: doorBufferUsage(usage),
		transient: (usage & DOOR_BUFFER_TRANSIENT) != 0,
	});
	if (buffer.id != 0) { device.queue.writeBuffer(buffer, 0, data); }
	return buffer.id;
}

// A storage buffer also copies out, so a compute result can be read back (doorReadBuffer).
function doorBufferUsage(usage: int32): int32 {
	let flags = GPUBufferUsage.COPY_DST as int32;
	if ((usage & DOOR_BUFFER_VERTEX) != 0) { flags |= GPUBufferUsage.VERTEX as int32; }
	if ((usage & DOOR_BUFFER_INDEX) != 0) { flags |= GPUBufferUsage.INDEX as int32; }
	if ((usage & DOOR_BUFFER_STORAGE) != 0) {
		requireFeature(Feature.StorageBuffers, "makeBuffer with DOOR_BUFFER_STORAGE");
		flags |= (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_SRC as int32);
	}
	if ((usage & DOOR_BUFFER_INDIRECT) != 0) { flags |= GPUBufferUsage.INDIRECT as int32; }
	return flags;
}

function bufferLabel(usage: int32): string {
	if ((usage & DOOR_BUFFER_STORAGE) != 0) { return "makeBuffer storage"; }
	if ((usage & DOOR_BUFFER_INDEX) != 0) { return "makeBuffer index"; }
	if ((usage & DOOR_BUFFER_INDIRECT) != 0) { return "makeBuffer indirect"; }
	return "makeBuffer vertex";
}

// sokol's sg_update_buffer: the whole content from offset 0, refused past the buffer's size.
export function doorUpdateBufferOf<T>(id: uint32, data: Readonly<Span<T>>): int32 {
	return doorUpdateBufferRangeOf(id, 0, data);
}

// The same write from a byte offset, so a caller uploads only the ranges it changed; 0 when the
// range is empty, misaligned to 4 or past the buffer's size.
export function doorUpdateBufferRangeOf<T>(id: uint32, byteOffset: int64, data: Readonly<Span<T>>): int32 {
	const buffer: GPUBuffer = { id };
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes <= 0 || !buffer.isAlive() || byteOffset < 0 || (byteOffset & 3) != 0 || byteOffset + bytes > buffer.size()) { return 0; }
	device.queue.writeBuffer(buffer, byteOffset, data);
	frameStats[DOOR_STAT_BUFFER_BYTES] += bytes;
	return 1;
}

export function doorCopyBuffer(
	source: uint32,
	sourceOffset: int64,
	destination: uint32,
	destinationOffset: int64,
	size: int64,
): void {
	stopOnOpenPass("copyBuffer");
	frameEncoder().copyBufferToBuffer(
		{ id: source }, sourceOffset, { id: destination }, destinationOffset, size,
	);
}

function appendCursorOf(id: uint32, frame: uint32): int32 {
	const slot = slotOf(id);
	while (appendCursors.length <= slot) {
		appendCursors.push({ buffer: 0, frame: 0, position: 0, size: 0 });
	}
	if (appendCursors[slot].buffer != id) {
		const buffer: GPUBuffer = { id };
		appendCursors[slot] = { buffer: id, frame, position: 0, size: buffer.size() };
	}
	return slot;
}

// sokol's sg_append_buffer: each append lands after the last one this frame, 4-byte aligned,
// and returns its offset; the first append of a frame starts at 0. -1 when it does not fit.
export function doorAppendBufferOf<T>(id: uint32, data: Readonly<Span<T>>): int64 {
	const frame = device.frameIndex();
	const at = appendCursorOf(id, frame);
	if (appendCursors[at].frame != frame) {
		appendCursors[at].frame = frame;
		appendCursors[at].position = 0;
	}
	const offset = appendCursors[at].position;
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (offset + bytes > appendCursors[at].size) { return -1; }
	if (bytes > 0) {
		const buffer: GPUBuffer = { id };
		device.queue.writeBuffer(buffer, offset, data);
	}
	frameStats[DOOR_STAT_BUFFER_BYTES] += bytes;
	appendCursors[at].position = alignedToFour(offset + bytes);
	return offset;
}

export function doorDestroyBuffer(id: uint32): void {
	if (id == 0) { return; }
	untrackBuffer(id);
	applied.valid = false;
	const buffer: GPUBuffer = { id };
	buffer.destroy();
	const slot = slotOf(id);
	if (slot < appendCursors.length && appendCursors[slot].buffer == id) {
		appendCursors[slot] = { buffer: 0, frame: 0, position: 0, size: 0 };
	}
}

export function doorBufferAlive(id: uint32): int32 {
	const buffer: GPUBuffer = { id };
	return buffer.isAlive() ? 1 : 0;
}

export function doorBufferSize(id: uint32): int64 {
	if (id == 0) { return 0; }
	const buffer: GPUBuffer = { id };
	return buffer.size();
}

// A sampled texture of PixelFormat `format`; `data` empty leaves it to doorUpdateTexture.
export function doorMakeTexture(
	width: int32,
	height: int32,
	format: int32,
	data: Readonly<Span<uint8>>,
): uint32 {
	if (width <= 0 || height <= 0) { return 0; }
	const texture = makeTexture({
		label: "makeTexture",
		size: texture2dSize(width, height),
		format: textureFormatOf(format as PixelFormat),
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST |
			GPUTextureUsage.COPY_SRC,
		sampleCount: 1,
	}, false);
	if (texture.id != 0 && data.length > 0) { doorUpdateTexture(texture.id, data); }
	return texture.id;
}

// sokol's sg_update_image: the whole texture, `data` exactly its rows.
export function doorUpdateTexture(id: uint32, data: Readonly<Span<uint8>>): void {
	doorUpdateTextureOf(id, data);
}

export function doorUpdateTextureOf<T>(id: uint32, data: Readonly<Span<T>>): void {
	const texture: GPUTexture = { id };
	if (!texture.isAlive()) { return; }
	const width = texture.width();
	const height = texture.height();
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes % (height as int64) != 0) {
		stop("updateTexture of " + String(bytes) + " bytes is not whole rows of a texture " +
			String(height) + " high");
	}
	const rowBytes = bytes / (height as int64);
	frameStats[DOOR_STAT_IMAGE_BYTES] += bytes;
	device.queue.writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow: rowBytes as int32, rowsPerImage: height },
		texture2dSize(width, height),
	);
}

// A partial sampled-texture write: `data` starts at the rectangle's first texel and holds rows
// `bytesPerRow` apart, the last one only as far as the rectangle's width.
export function doorUpdateTextureRect(
	id: uint32,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	bytesPerRow: int32,
	data: Readonly<Span<uint8>>,
): void {
	const texture: GPUTexture = { id };
	if (!texture.isAlive()) { return; }
	frameStats[DOOR_STAT_IMAGE_BYTES] += data.length as int64;
	device.queue.writeTexture(
		{ texture, origin: { x, y, z: 0 } },
		data,
		{ offset: 0, bytesPerRow, rowsPerImage: height },
		texture2dSize(width, height),
	);
}

export function doorTextureWidth(id: uint32): int32 {
	if (id == 0) { return 0; }
	const texture: GPUTexture = { id };
	return texture.width();
}

export function doorTextureHeight(id: uint32): int32 {
	if (id == 0) { return 0; }
	const texture: GPUTexture = { id };
	return texture.height();
}

export function doorViewImage(view: uint32): uint32 {
	const textureView: GPUTextureView = { id: view };
	return textureView.isAlive() ? textureView.texture().id : 0;
}

function viewIsColorAttachmentRead(view: uint32): boolean {
	const image = doorViewImage(view);
	if (image == 0) { return false; }
	const texture: GPUTexture = { id: image };
	const format = texture.format();
	const depth = format == "depth32float" || format == "depth24plus-stencil8";
	return !depth && (texture.usage() & (GPUTextureUsage.RENDER_ATTACHMENT as int32)) != 0;
}

// sokol's sg_query_image_usage(sg_query_view_image(view)).color_attachment, answered from the
// view's pool slot as sokol answers it from its pool fields.
export function doorViewIsColorAttachment(view: uint32): int32 {
	const slot = slotOf(view);
	if (slot < viewClasses.length && viewClasses[slot].view == view) {
		return viewClasses[slot].colorAttachment ? 1 : 0;
	}
	const colorAttachment = viewIsColorAttachmentRead(view);
	while (viewClasses.length <= slot) { viewClasses.push({ view: 0, colorAttachment: false }); }
	viewClasses[slot] = { view, colorAttachment };
	return colorAttachment ? 1 : 0;
}

// ---- draw ----

export function doorApplyPipeline(pipeline: uint32): void {
	stopInComputePass("applyPipeline");
	frameStats[DOOR_STAT_PIPELINES]++;
	const index = pipelineIndex(pipeline);
	if (index != current) {
		frameStats[DOOR_STAT_PIPELINE_CHANGES]++;
		current = index;
		applied.valid = false;
		pass.setPipeline(pipelines[current].pipeline);
		clearUniformSlots();
	}
}

// Sets the stencil reference of the draws that follow, which h3d's driver sets per draw when it
// changed (h3d/impl/DX12Driver.hx:2516): a call with the value the pass already has does nothing.
// The pipeline applied last must have a stencil.
export function doorApplyStencilReference(reference: uint8): void {
	stopInComputePass("applyStencilReference");
	if (current < 0) { stop("applyStencilReference before applyPipeline"); }
	if (!pipelines[current].stenciled) {
		stop("applyStencilReference on pipeline " + String(pipelines[current].pipeline.id) +
			", which has no stencil");
	}
	if (reference == stencilReference) { return; }
	stencilReference = reference;
	pass.setStencilReference(reference as uint32);
}

// The stencil reference the open pass has: 0 from its start until doorApplyStencilReference sets it.
export function doorStencilReference(): uint8 { return stencilReference; }

// The stamp of the apply that last wrote `slot` for the current pipeline, 0 when none did: a
// layer that applied a block earlier compares it with the stamp it kept to know the block is
// still the one bound.
export function doorUniformStamp(slot: int32): int32 {
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { stop("uniform stamp of slot " + String(slot)); }
	return uniformStamps[slot];
}

function sameKey(a: BindKey, b: BindKey): boolean {
	if (a.pipeline != b.pipeline) { return false; }
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if (a.views[i] != b.views[i]) { return false; }
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if (a.samplers[i] != b.samplers[i]) { return false; }
	}
	if (a.storage != b.storage) { return false; }
	if (a.storage == 0) { return true; }
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if (a.offsets[i] != b.offsets[i] || a.sizes[i] != b.sizes[i]) { return false; }
	}
	return true;
}

function keyHash(key: BindKey): int32 {
	let h: uint32 = key.pipeline * 2654435761;
	for (let i = 0; i < VIEW_SLOTS; i++) { h = (h ^ key.views[i]) * 16777619; }
	for (let i = 0; i < SAMPLER_SLOTS; i++) { h = (h ^ key.samplers[i]) * 16777619; }
	for (let i = 0; i < VIEW_SLOTS && key.storage != 0; i++) {
		h = (h ^ (key.offsets[i] as uint32)) * 16777619;
		h = (h ^ (key.sizes[i] as uint32)) * 16777619;
	}
	return (h & ((BIND_GROUP_CACHE - 1) as uint32)) as int32;
}

function linkNewest(at: int32): void {
	bindCache[at].usedBefore = newestBind;
	bindCache[at].usedAfter = -1;
	if (newestBind >= 0) { bindCache[newestBind].usedAfter = at; } else { oldestBind = at; }
	newestBind = at;
}

function unlinkUse(at: int32): void {
	const before = bindCache[at].usedBefore;
	const after = bindCache[at].usedAfter;
	if (before >= 0) { bindCache[before].usedAfter = after; } else { oldestBind = after; }
	if (after >= 0) { bindCache[after].usedBefore = before; } else { newestBind = before; }
}

function unlinkHash(at: int32): void {
	const head = keyHash(bindCache[at].key);
	if (bindHeads[head] == at) {
		bindHeads[head] = bindCache[at].nextOfHash;
		return;
	}
	let before = bindHeads[head];
	while (bindCache[before].nextOfHash != at) { before = bindCache[before].nextOfHash; }
	bindCache[before].nextOfHash = bindCache[at].nextOfHash;
}

// The group made for `key`, id 0 when none was.
function cachedGroup(key: BindKey): GPUBindGroup {
	if (bindHeads.length == 0) {
		for (let i = 0; i < BIND_GROUP_CACHE; i++) { bindHeads.push(-1); }
	}
	for (let at = bindHeads[keyHash(key)]; at >= 0; at = bindCache[at].nextOfHash) {
		if (!sameKey(bindCache[at].key, key)) { continue; }
		if (at != newestBind) {
			unlinkUse(at);
			linkNewest(at);
		}
		return bindCache[at].group;
	}
	return { id: 0 };
}

// bgfx's StateCacheLru (renderer.h:578-600 @0d1856c): keys of one hash live side by side, and a
// full cache gives up the group used longest ago.
function cacheGroup(key: BindKey, group: GPUBindGroup): void {
	let at = bindCache.length as int32;
	if (at == BIND_GROUP_CACHE) {
		at = oldestBind;
		unlinkUse(at);
		unlinkHash(at);
		bindCache[at].group.destroy();
		applied.valid = false;
	}
	const head = keyHash(key);
	const entry: BindEntry = {
		key, group, nextOfHash: bindHeads[head], usedBefore: -1, usedAfter: -1,
	};
	if (at == (bindCache.length as int32)) { bindCache.push(entry); } else { bindCache[at] = entry; }
	bindHeads[head] = at;
	linkNewest(at);
}

function resourceGroup(key: BindKey): GPUBindGroup {
	const held = cachedGroup(key);
	if (held.id != 0) { return held; }
	const record = pipelines[current];
	let descriptor = {
		label: "applyBindings",
		layout: record.pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP),
	} as GPUBindGroupDescriptor;
	let n = 0;
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((record.textureMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = { binding: i, textureView: { id: key.views[i] } };
		n++;
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if ((record.samplerMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = {
			binding: SAMPLER_BINDING_BASE + i,
			sampler: { id: key.samplers[i] },
		};
		n++;
	}
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((key.storage & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = {
			binding: i,
			buffer: { id: key.views[i] },
			offset: key.offsets[i],
			size: key.sizes[i],
		};
		n++;
	}
	const group = device.createBindGroup(descriptor);
	bindStats.groupsMade++;
	cacheGroup(key, group);
	return group;
}

export function doorStorageGroup(
	pipeline: GPUComputePipeline,
	buffers: uint32,
	views: uint32,
	samplerSlots: uint32,
	resources: Readonly<Span<uint32>>,
	offsets: Readonly<Span<int64>>,
	sizes: Readonly<Span<int64>>,
	samplers: Readonly<Span<uint32>>,
): GPUBindGroup {
	let key: BindKey = { pipeline: pipeline.id, storage: buffers };
	for (let i = 0; i < VIEW_SLOTS; i++) {
		const bit = (1 as uint32) << (i as uint32);
		if (((buffers | views) & bit) != 0) { key.views[i] = resources[i]; }
		if ((buffers & bit) == 0) { continue; }
		if (i < offsets.length) { key.offsets[i] = offsets[i]; }
		if (i < sizes.length) { key.sizes[i] = sizes[i]; }
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if ((samplerSlots & ((1 as uint32) << (i as uint32))) != 0) { key.samplers[i] = samplers[i]; }
	}
	const held = cachedGroup(key);
	if (held.id != 0) { return held; }
	let descriptor = {
		label: "applyComputeBindings",
		layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP),
	} as GPUBindGroupDescriptor;
	let n = 0;
	for (let i = 0; i < VIEW_SLOTS; i++) {
		const bit = (1 as uint32) << (i as uint32);
		if ((buffers & bit) != 0) {
			descriptor.entries[n] = {
				binding: i,
				buffer: { id: key.views[i] },
				offset: key.offsets[i],
				size: key.sizes[i],
			};
			n++;
		} else if ((views & bit) != 0) {
			descriptor.entries[n] = { binding: i, textureView: { id: key.views[i] } };
			n++;
		}
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if ((samplerSlots & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = {
			binding: SAMPLER_BINDING_BASE + i,
			sampler: { id: key.samplers[i] },
		};
		n++;
	}
	const group = device.createBindGroup(descriptor);
	bindStats.groupsMade++;
	cacheGroup(key, group);
	return group;
}

// `vertexOffsets` are sokol's vertex_buffer_offsets, in bytes.
export function doorApplyBindings(
	bindings: Readonly<Span<uint32>>,
	vertexOffsets: Readonly<Span<int32>>,
): void {
	doorApplyStorageBindings(bindings, vertexOffsets, []);
}

// `storage[slot]` fills each storage slot the applied program reads; a storage slot takes no view.
export function doorApplyStorageBindings(
	bindings: Readonly<Span<uint32>>,
	vertexOffsets: Readonly<Span<int32>>,
	storage: Readonly<Span<DoorStorageBinding>>,
): void {
	stopInComputePass("applyBindings");
	if (bindings.length < DOOR_BINDING_LENGTH) {
		stop("applyBindings descriptor holds " + String(bindings.length) + " of " +
			String(DOOR_BINDING_LENGTH) + " words");
	}
	if (current < 0) { stop("applyBindings before applyPipeline"); }
	for (let i = 0; i < GPU_MAX_VERTEX_BUFFERS; i++) {
		const buffer = bindings[DOOR_BINDING_VERTEX_BUFFER + i];
		const offset = i < vertexOffsets.length ? vertexOffsets[i] : 0;
		if (buffer != 0 && (!applied.valid || buffer != applied.words[i] || offset != applied.offsets[i])) {
			pass.setVertexBuffer(i as int32, { id: buffer }, offset as int64);
			bindStats.bindCalls++;
		}
		applied.words[i] = buffer;
		applied.offsets[i] = offset;
	}
	const indexBuffer = bindings[DOOR_BINDING_INDEX_BUFFER];
	if (pipelines[current].indexed && (!applied.valid || indexBuffer != applied.words[DOOR_BINDING_INDEX_BUFFER])) {
		pass.setIndexBuffer({ id: indexBuffer }, pipelines[current].indexFormat, 0);
		bindStats.bindCalls++;
	}
	applied.words[DOOR_BINDING_INDEX_BUFFER] = indexBuffer;
	const record = pipelines[current];
	let sameResources = applied.valid;
	for (let i = 0; sameResources && i < VIEW_SLOTS; i++) {
		const at = DOOR_BINDING_VIEW + i;
		const read = (pipelines[current].textureMask & ((1 as uint32) << (i as uint32))) != 0;
		if (read && bindings[at] != applied.words[at]) { sameResources = false; }
	}
	for (let i = 0; sameResources && i < SAMPLER_SLOTS; i++) {
		const at = DOOR_BINDING_SAMPLER + i;
		const read = (pipelines[current].samplerMask & ((1 as uint32) << (i as uint32))) != 0;
		if (read && bindings[at] != applied.words[at]) { sameResources = false; }
	}
	if (record.textureMask == 0 && record.samplerMask == 0 && record.storageMask == 0) {
		applied.valid = true;
		return;
	}
	if (sameResources && record.storageMask == 0) { return; }
	let key: BindKey = { pipeline: record.pipeline.id, storage: record.storageMask };
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((record.textureMask & ((1 as uint32) << (i as uint32))) != 0) {
			key.views[i] = bindings[DOOR_BINDING_VIEW + i];
		}
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if ((pipelines[current].samplerMask & ((1 as uint32) << (i as uint32))) != 0) {
			key.samplers[i] = bindings[DOOR_BINDING_SAMPLER + i];
		}
	}
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((record.storageMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		if (i >= (storage.length as int32) || storage[i].buffer == 0) {
			stop(`applyBindings holds no buffer for the storage slot ${i} pipeline ` +
				`${record.pipeline.id} reads`);
		}
		key.views[i] = storage[i].buffer;
		key.offsets[i] = storage[i].offset;
		key.sizes[i] = storage[i].size;
	}
	pass.setBindGroup(GPU_RESOURCE_GROUP, resourceGroup(key), []);
	bindStats.bindCalls++;
	for (let i = DOOR_BINDING_VIEW; i < DOOR_BINDING_LENGTH; i++) { applied.words[i] = bindings[i]; }
	applied.valid = true;
}

export function doorUniformRingId(): uint32 { return uniformRing.id; }

function growUniformRing(bytes: int64): void {
	let size = uniformRingBytes * 2;
	while (size < bytes) { size = size * 2; }
	retiredUniformRings.push(uniformRing.id);
	uniformRing = makeUniformRing(size);
	uniformRingBytes = size;
	uniformCursor = 0;
}

export function doorStageUniformsOf<T>(data: Readonly<Span<T>>): uint32 {
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (uniformCursor + bytes > uniformRingBytes) { growUniformRing(bytes); }
	device.queue.writeBuffer(uniformRing, uniformCursor, data);
	frameStats[DOOR_STAT_UNIFORM_APPLIES]++;
	const offset = uniformCursor as uint32;
	uniformCursor = (uniformCursor + bytes + (UNIFORM_ALIGNMENT - 1)) & ~(UNIFORM_ALIGNMENT - 1);
	return offset;
}

export function doorUniformGroup(
	layout: GPUBindGroupLayout, mask: uint32, blockBytes: Readonly<Span<int32>>,
): GPUBindGroup {
	return uniformGroupOn(layout, mask, blockBytes, [0, 0, 0, 0, 0, 0, 0, 0]);
}

function uniformGroupOn(
	layout: GPUBindGroupLayout, mask: uint32, blockBytes: Readonly<Span<int32>>, rings: Readonly<Span<uint32>>,
): GPUBindGroup {
	let entries = { label: "uniforms", layout } as GPUBindGroupDescriptor;
	let n = 0;
	for (let slot = 0; slot < DOOR_UNIFORM_SLOTS; slot++) {
		if ((mask & ((1 as uint32) << (slot as uint32))) == 0) { continue; }
		const ring: GPUBuffer = { id: rings[slot] != 0 ? rings[slot] : uniformRing.id };
		entries.entries[n] = { binding: slot, buffer: ring, size: blockBytes[slot] as int64 };
		n++;
	}
	return device.createBindGroup(entries);
}

export function doorUniformRingsMixed(mask: uint32, rings: Readonly<Span<uint32>>): boolean {
	for (let slot = 0; slot < DOOR_UNIFORM_SLOTS; slot++) {
		if ((mask & ((1 as uint32) << (slot as uint32))) == 0) { continue; }
		if (rings[slot] != 0 && rings[slot] != uniformRing.id) { return true; }
	}
	return false;
}

export function doorUniformGroupThisFrame(
	layout: GPUBindGroupLayout, mask: uint32, blockBytes: Readonly<Span<int32>>, rings: Readonly<Span<uint32>>,
): GPUBindGroup {
	const group = uniformGroupOn(layout, mask, blockBytes, rings);
	retiredUniformGroups.push(group.id);
	return group;
}

export function doorRetireUniformGroup(group: GPUBindGroup): void {
	if (group.id != 0) { retiredUniformGroups.push(group.id); }
}

function currentUniformGroup(): GPUBindGroup {
	const mask = pipelines[current].uniformMask;
	const mixed = doorUniformRingsMixed(mask, uniformSlotRings);
	if (!mixed && pipelines[current].groupRing == uniformRing.id) { return pipelines[current].uniformGroup; }
	const layout = pipelines[current].pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP);
	if (mixed) { return doorUniformGroupThisFrame(layout, mask, pipelines[current].uniformBytes, uniformSlotRings); }
	doorRetireUniformGroup(pipelines[current].uniformGroup);
	pipelines[current].uniformGroup = doorUniformGroup(layout, mask, pipelines[current].uniformBytes);
	pipelines[current].groupRing = uniformRing.id;
	return pipelines[current].uniformGroup;
}

export function doorApplyUniformsOf<T>(slot: int32, data: Readonly<Span<T>>): void {
	stopInComputePass("applyUniforms");
	if (current < 0) { stop("applyUniforms before applyPipeline"); }
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { stop("applyUniforms to slot " + String(slot)); }
	uniformOffsets[slot] = doorStageUniformsOf(data);
	uniformSlotRings[slot] = uniformRing.id;
	uniformStampCounter++;
	uniformStamps[slot] = uniformStampCounter;
	let n = 0;
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		if ((pipelines[current].uniformMask & ((1 as uint32) << (s as uint32))) == 0) { continue; }
		dynamicOffsets[n] = uniformOffsets[s];
		n++;
	}
	pass.setBindGroup(GPU_UNIFORM_GROUP, currentUniformGroup(), dynamicOffsets[0..n]);
}

function requireAppliedBlocks(): void {
	const mask = pipelines[current].uniformMask;
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		if ((mask & ((1 as uint32) << (s as uint32))) != 0 && uniformStamps[s] == 0) {
			stop("draw with a pipeline that declares a uniform block at slot " + String(s) +
				" and none was applied since the pipeline was set");
		}
	}
}

export function doorDraw(base: int32, count: int32, instances: int32): void {
	stopInComputePass("draw");
	frameStats[DOOR_STAT_DRAWS]++;
	if (current >= 0) { requireAppliedBlocks(); }
	if (current >= 0 && pipelines[current].indexed) {
		pass.drawIndexed(count, instances, base, 0, 0);
	} else {
		pass.draw(count, instances, base, 0);
	}
}

// Heaps' drawInstanced with a command buffer: `drawCount` records of five uint32 (index count,
// instance count, first index, base vertex, first instance) from byte `offset` of `buffer`.
export function doorDrawIndirect(buffer: uint32, offset: int64, drawCount: int32): void {
	stopInComputePass("drawIndirect");
	frameStats[DOOR_STAT_DRAWS]++;
	if (current < 0 || !pipelines[current].indexed) {
		stop("doorDrawIndirect needs an applied pipeline with an index buffer");
	}
	requireAppliedBlocks();
	pass.multiDrawIndexedIndirect({ id: buffer }, offset, drawCount);
}

export function doorApplyScissor(x: int32, y: int32, width: int32, height: int32): void {
	stopInComputePass("applyScissor");
	const left = Math.min(Math.max(x, 0), passWidth);
	const top = Math.min(Math.max(y, 0), passHeight);
	const right = Math.max(Math.min(x + width, passWidth), left);
	const bottom = Math.max(Math.min(y + height, passHeight), top);
	pass.setScissorRect(left, top, right - left, bottom - top);
}

function measurePass(view: uint32): void {
	const attachment: GPUTextureView = { id: view };
	const level = attachment.baseMipLevel();
	passWidth = mipSide(attachment.texture().width(), level);
	passHeight = mipSide(attachment.texture().height(), level);
}

const READBACK_ROW_ALIGNMENT = 256;

// The rows of a w x h rectangle at (x, y) of mip 0, layer 0, tightly packed, top row first, in the
// texture's own texels. The copy rides the frame's encoder and submits it, so earlier passes have run.
function readTexelRows(
	texture: GPUTexture, x: int32, y: int32, width: int32, height: int32, texel: int32, out: Span<uint8>,
): void {
	const rowBytes = width * texel;
	const bytesPerRow = (rowBytes + READBACK_ROW_ALIGNMENT - 1) & ~(READBACK_ROW_ALIGNMENT - 1);
	const staging = device.createBuffer({
		label: "readTexture",
		size: (bytesPerRow as int64) * (height as int64),
		usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	frameEncoder().copyTextureToBuffer(
		{ texture, mipLevel: 0, origin: { x, y, z: 0 } },
		{ buffer: staging, offset: 0, bytesPerRow, rowsPerImage: height },
		texture2dSize(width, height),
	);
	device.queue.submit(frameEncoder().finish());
	encoder = { id: 0 };
	staging.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const mapped = staging.getMappedRange(0, 0);
	for (let row = 0; row < height; row++) {
		for (let byte = 0; byte < rowBytes; byte++) { out[row * rowBytes + byte] = mapped[row * bytesPerRow + byte]; }
	}
	staging.unmap();
	staging.destroy();
}

// Tightly packed RGBA8 rows, top row first, of a w x h rectangle at (x, y) of an RGBA8 or BGRA8
// texture. 0 when `out` is not exactly w * h * 4 bytes.
function readTexture(
	texture: GPUTexture,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	out: Span<uint8>,
): int32 {
	stopOnOpenPass("readTexture");
	const expectedBytes = (width as int64) * (height as int64) * 4;
	if (width <= 0 || height <= 0 || (out.length as int64) != expectedBytes) { return 0; }
	const format = texture.format();
	if (format != "rgba8unorm" && format != "bgra8unorm") {
		stop("readTexture of " + format + ", which is neither rgba8unorm nor bgra8unorm");
	}
	readTexelRows(texture, x, y, width, height, 4, out);
	if (format == "bgra8unorm") {
		for (let at = 0; at < out.length; at += 4) {
			const blue = out[at];
			out[at] = out[at + 2];
			out[at + 2] = blue;
		}
	}
	return 1;
}

// The rectangle's texels as the texture stores them, for a float or other colour format
// (doorReadTexture swizzles to RGBA8 and takes only RGBA8 and BGRA8). 0 when `out` is not exactly
// w * h * texelBytes(format) bytes.
export function doorReadTextureTexels(
	image: uint32, x: int32, y: int32, width: int32, height: int32, out: Span<uint8>,
): int32 {
	const texture: GPUTexture = { id: image };
	if (!texture.isAlive()) {
		stop("readTextureTexels of image " + String(image) + ", which is not alive");
	}
	stopOnOpenPass("readTextureTexels");
	const format = texture.format();
	if (format == "depth32float" || format == "depth24plus-stencil8") {
		stop("readTextureTexels of " + format + ", a depth format");
	}
	const texel = texelBytes(format) as int32;
	if (width <= 0 || height <= 0 || (out.length as int64) != (width as int64) * (height as int64) * (texel as int64)) {
		return 0;
	}
	readTexelRows(texture, x, y, width, height, texel, out);
	return 1;
}

export function doorReadTexture(
	image: uint32,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	out: Span<uint8>,
): int32 {
	const texture: GPUTexture = { id: image };
	if (!texture.isAlive()) {
		stop("readTexture of image " + String(image) + ", which is not alive");
	}
	return readTexture(texture, x, y, width, height, out);
}

function currentSwapchain(): GPUNativeSwapchain {
	return {
		width: voidSwapchainWidth(),
		height: voidSwapchainHeight(),
		sampleCount: voidSwapchainSampleCount(),
		renderView: voidSwapchainRenderView(),
		resolveView: voidSwapchainResolveView(),
		depthStencilView: voidSwapchainDepthStencilView(),
	};
}

function swapchainTexture(): GPUTexture {
	return getCurrentTexture(currentSwapchain());
}

// The screen pass's color target as of the last frame that drew it: the whole swapchain buffer.
export function doorReadScreen(out: Span<uint8>): int32 {
	when (!js) {
		if (voidSwapchainRotation() != 0) {
			const upright: GPUTexture = { id: doorTurnedScreen() };
			return readTexture(upright, 0, 0, upright.width(), upright.height(), out);
		}
	}
	return readTexture(
		swapchainTexture(),
		0,
		0,
		voidSwapchainWidth(),
		voidSwapchainHeight(),
		out,
	);
}

// The bytes of a buffer that copies out (a storage buffer), all of them; 0 when `out` is not its
// size. The copy rides the frame's encoder and submits it, so earlier passes have run.
export function doorReadBuffer(id: uint32, out: Span<uint8>): int32 {
	stopOnOpenPass("readBuffer");
	const buffer: GPUBuffer = { id };
	if (!buffer.isAlive()) { stop("readBuffer of buffer " + String(id) + ", which is not alive"); }
	const size = buffer.size();
	if ((out.length as int64) != size) { return 0; }
	const staging = device.createBuffer({
		label: "readBuffer",
		size,
		usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	frameEncoder().copyBufferToBuffer(buffer, 0, staging, 0, size);
	device.queue.submit(frameEncoder().finish());
	encoder = { id: 0 };
	staging.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const mapped = staging.getMappedRange(0, 0);
	for (let i = 0; i < out.length; i++) { out[i] = mapped[i]; }
	staging.unmap();
	staging.destroy();
	return 1;
}

// ---- passes ----

function endCall(open: PassState): string {
	return open == PassState.Compute ? "endComputePass" : "endPass";
}

// Each refusal is "" for a call the open pass allows.
export function openPassRefusal(call: string, open: PassState): string {
	if (open == PassState.None) { return ""; }
	return call + " with a pass already open; " + endCall(open) + " ends it";
}

export function renderCallRefusal(call: string, open: PassState): string {
	if (open != PassState.Compute) { return ""; }
	return call + " inside a compute pass; endComputePass ends it";
}

export function computeCallRefusal(call: string, open: PassState): string {
	if (open == PassState.Compute) { return ""; }
	if (open == PassState.None) {
		return call + " with no compute pass open; beginComputePass opens one";
	}
	return call + " inside a render pass; " + endCall(open) +
		" ends it before beginComputePass opens a compute pass";
}

@noinline function stopOnOpenPass(call: string): void {
	const refusal = openPassRefusal(call, openPass);
	if (refusal != "") { stop(refusal); }
}

@noinline function stopInComputePass(call: string): void {
	const refusal = renderCallRefusal(call, openPass);
	if (refusal != "") { stop(refusal); }
}

export function doorOpenComputePass(): void {
	stopOnOpenPass("beginComputePass");
	openPass = PassState.Compute;
	current = -1;
}

export function doorRequireComputePass(call: string): void {
	const refusal = computeCallRefusal(call, openPass);
	if (refusal != "") { stop(refusal); }
}

export function doorCloseComputePass(): void {
	doorRequireComputePass("endComputePass");
	openPass = PassState.None;
	current = -1;
}

function timestampsOf(label: string): GPUPassTimestampWrites {
	if (timerState() == GPU_TIMER_ON) { return timerPassWrites(label); }
	return {
		querySet: { id: 0 },
		beginningOfPassWriteIndex: GPU_NO_QUERY_INDEX,
		endOfPassWriteIndex: GPU_NO_QUERY_INDEX,
	};
}

// The GPU time of each pass, read GPU_TIMER_RING - 1 frames after it was drawn so the read never
// waits (src/gpu/gpuTimer.ms). Returns GPU_TIMER_ON or GPU_TIMER_UNSUPPORTED.
export function doorEnableGpuTimer(maxPasses: int32): int32 {
	return timerEnable(device, maxPasses);
}
export function doorGpuTimerState(): int32 { return timerState(); }
export function doorGpuTimerFrame(): int64 { return timerResultFrame(); }
export function doorGpuTimerPassCount(): int32 { return timerResultCount(); }
export function doorGpuTimerPassMs(index: int32): float64 { return timerResultMs(index); }
export function doorGpuTimerPassLabel(index: int32): string { return timerResultLabel(index); }

export function doorDevice(): GPUDevice { return device; }

// The stencil aspect of a depth attachment: only a depth24plus-stencil8 view has one, and the
// pass then clears it to `clear` or loads it when that is null, and stores it as it stores depth.
function withStencilOps(
	attachment: GPURenderPassDepthStencilAttachment,
	texture: GPUTexture,
	clear: uint8 | null,
): GPURenderPassDepthStencilAttachment {
	if (texture.format() != "depth24plus-stencil8") { return attachment; }
	let stencil = attachment;
	stencil.stencilLoadOp = clear == null ? "load" : "clear";
	stencil.stencilClearValue = clear == null ? 0 : clear as uint32;
	stencil.stencilStoreOp = attachment.depthStoreOp;
	return stencil;
}

export function frameEncoder(): GPUCommandEncoder {
	if (encoder.id == 0) { encoder = device.createCommandEncoder(); }
	return encoder;
}

export function doorBeginPass(
	colors: Readonly<Span<ColorAttachment>>, depth: DepthAttachment,
): void {
	if ((colors.length as int32) > DOOR_MAX_COLOR_ATTACHMENTS) {
		stop("beginPass takes at most " + String(DOOR_MAX_COLOR_ATTACHMENTS) +
			" color attachments, given " + String(colors.length));
	}
	stopOnOpenPass("beginPass");
	let descriptor = { label: null } as GPURenderPassDescriptor;
	for (let i = 0; i < (colors.length as int32); i++) {
		const view = colors[i].view;
		if (view == 0) { continue; }
		if (doorViewAlive(view) == 0) {
			stop("beginPass on color attachment " + String(i) + ", whose view " + String(view) +
				" is not alive");
		}
		descriptor.colorAttachments[i] = {
			view: { id: view },
			resolveTarget: { id: 0 },
			clearValue: {
				r: colors[i].clear.x,
				g: colors[i].clear.y,
				b: colors[i].clear.z,
				a: colors[i].clear.w,
			},
			loadOp: LOAD_OPS[colors[i].load as int32],
			storeOp: "store",
		};
	}
	if (depth.view != 0) {
		if (doorViewAlive(depth.view) == 0) {
			stop("beginPass on the depth attachment, whose view " + String(depth.view) +
				" is not alive");
		}
		const depthImage: GPUTexture = { id: doorViewImage(depth.view) };
		if (depth.stencilClear != null && depthImage.format() != "depth24plus-stencil8") {
			stop("beginPass clears the stencil of the depth attachment, whose view " +
				String(depth.view) + " has no stencil bits; DepthStencil does");
		}
		descriptor.depthStencilAttachment = withStencilOps({
			view: { id: depth.view },
			depthClearValue: depth.clear,
			depthLoadOp: LOAD_OPS[depth.load as int32],
			depthStoreOp: STORE_OPS[depth.store as int32],
		}, depthImage, depth.stencilClear);
	}
	descriptor.timestampWrites = timestampsOf("target");
	pass = frameEncoder().beginRenderPass(descriptor);
	frameStats[DOOR_STAT_PASSES]++;
	openPass = PassState.Target;
	stencilReference = 0;
	passViews = [0, 0, 0, 0, 0];
	for (let i = 0; i < (colors.length as int32); i++) {
		passViews[i] = colors[i].view;
	}
	passViews[DOOR_MAX_COLOR_ATTACHMENTS] = depth.view;
	for (let i = 0; i < PASS_VIEW_SLOTS; i++) {
		if (passViews[i] != 0) { measurePass(passViews[i]); break; }
	}
	current = -1;
}

export function doorBeginColorPass(
	view: uint32,
	red: float32,
	green: float32,
	blue: float32,
	alpha: float32,
): void {
	stopOnOpenPass("beginColorPass");
	if (doorViewAlive(view) == 0) {
		stop("beginColorPass on view " + String(view) + ", which is not a live attachment");
	}
	let descriptor = { label: null } as GPURenderPassDescriptor;
	descriptor.colorAttachments[0] = {
		view: { id: view },
		resolveTarget: { id: 0 },
		clearValue: { r: red, g: green, b: blue, a: alpha },
		loadOp: "clear",
		storeOp: "store",
	};
	descriptor.timestampWrites = timestampsOf("color");
	pass = frameEncoder().beginRenderPass(descriptor);
	frameStats[DOOR_STAT_PASSES]++;
	openPass = PassState.Target;
	stencilReference = 0;
	passViews = [view, 0, 0, 0, 0];
	measurePass(view);
	current = -1;
}

export function doorBeginScreenPass(
	red: float32,
	green: float32,
	blue: float32,
	alpha: float32,
): void {
	stopOnOpenPass("beginScreenPass");
	const swapchain = currentSwapchain();
	const swapchainColor = getCurrentTexture(swapchain);
	const turn = voidSwapchainRotation();
	const quarter = turn == 90 || turn == 270;
	const width = quarter ? swapchain.height : swapchain.width;
	const height = quarter ? swapchain.width : swapchain.height;
	when (!js) {
		if (turn != 0) {
			keepTurnedScreen(width, height, swapchainColor.format(), swapchain.sampleCount);
		} else if (turnedColor.id != 0) {
			dropTurnedScreen();
		}
	}
	const screen = turn != 0 ? turnedColorView : swapchainColor.createView({ label: null });
	const resolve: GPUTextureView = turn != 0 ? turnedResolveView : { id: 0 };
	const depth = turn != 0 ? turnedDepth : getCurrentDepthTexture();
	if (screenPass.colorAttachments[0].view.id != screen.id || screenDepth != depth.id) {
		screenPass = { label: null } as GPURenderPassDescriptor;
		screenPass.colorAttachments[0] = {
			view: screen,
			resolveTarget: resolve,
			clearValue: { r: red, g: green, b: blue, a: alpha },
			loadOp: "clear",
			storeOp: resolve.id != 0 ? "discard" : "store",
		};
		if (depth.id != 0) {
			screenPass.depthStencilAttachment = withStencilOps({
				view: turn != 0 ? turnedDepthView : depth.createView({ label: null }),
				depthClearValue: 1,
				depthLoadOp: "clear",
				depthStoreOp: "discard",
			}, depth, 0);
		}
		screenDepth = depth.id;
	}
	screenPass.colorAttachments[0].clearValue = { r: red, g: green, b: blue, a: alpha };
	screenPass.timestampWrites = timestampsOf("screen");
	pass = frameEncoder().beginRenderPass(screenPass);
	frameStats[DOOR_STAT_PASSES]++;
	openPass = PassState.Screen;
	stencilReference = 0;
	passViews = [0, 0, 0, 0, 0];
	passWidth = width;
	passHeight = height;
	current = -1;
	screenTurn = turn;
}

when (!js) {
	// Godot's turned swapchain: drawn upright, turned by the compositor's blit before the submit
	// (rendering_device_driver_vulkan.cpp:3872-3888, renderer_compositor_rd.cpp:86-95 @e7cfa29).
	function keepTurnedScreen(width: int32, height: int32, format: GPUTextureFormat, sampleCount: int32): void {
		const samples = sampleCount == 0 ? 1 : sampleCount;
		if (turnedColor.id != 0 && turnedColor.width() == width && turnedColor.height() == height &&
			turnedColor.format() == format && turnedSamples == samples) {
			return;
		}
		dropTurnedScreen();
		turnedSamples = samples;
		const size = texture2dSize(width, height);
		const attachment = GPUTextureUsage.RENDER_ATTACHMENT as int32;
		const transient = attachment | (GPUTextureUsage.TRANSIENT_ATTACHMENT as int32);
		const sampled = GPUTextureUsage.TEXTURE_BINDING as int32;
		turnedColor = makeTexture({ label: "turnedScreen", size: size, format: format,
			usage: samples > 1 ? transient : attachment | sampled, sampleCount: samples }, true);
		turnedColorView = turnedColor.createView({ label: null });
		if (samples > 1) {
			turnedResolve = makeTexture({ label: "turnedScreenResolve", size: size, format: format,
				usage: attachment | sampled, sampleCount: 1 }, true);
			turnedResolveView = turnedResolve.createView({ label: null });
		}
		const depthFormat = environment().depthFormat;
		if (depthFormat != null) {
			turnedDepth = makeTexture({ label: "turnedScreenDepth", size: size, format: depthFormat,
				usage: transient, sampleCount: samples }, true);
			turnedDepthView = turnedDepth.createView({ label: null });
		}
	}

	function dropTurnedScreen(): void {
		for (const view of [turnedColorView, turnedResolveView, turnedDepthView]) { doorDestroyView(view.id); }
		turnedColorView = { id: 0 };
		turnedResolveView = { id: 0 };
		turnedDepthView = { id: 0 };
		for (const texture of [turnedColor, turnedResolve, turnedDepth]) {
			if (texture.id != 0) { untrackTexture(texture.id); texture.destroy(); }
		}
		turnedColor = { id: 0 };
		turnedResolve = { id: 0 };
		turnedDepth = { id: 0 };
	}

	export function doorScreenTurn(): int32 { return screenTurn; }
	export function doorTurnedScreen(): uint32 { return turnedResolve.id != 0 ? turnedResolve.id : turnedColor.id; }
	export function doorTurnedScreenView(): uint32 { return turnedResolveView.id != 0 ? turnedResolveView.id : turnedColorView.id; }

	export function doorBeginTurnPass(): void {
		stopOnOpenPass("beginTurnPass");
		if (screenTurn == 0) { stop("beginTurnPass with no turned screen pass this frame"); }
		const swapchain = currentSwapchain();
		let turnPass = { label: null } as GPURenderPassDescriptor;
		turnPass.colorAttachments[0] = {
			view: getCurrentTexture(swapchain).createView({ label: null }),
			resolveTarget: { id: 0 },
			clearValue: { r: 0, g: 0, b: 0, a: 1 },
			loadOp: "clear",
			storeOp: "store",
		};
		turnPass.timestampWrites = timestampsOf("turn");
		pass = frameEncoder().beginRenderPass(turnPass);
		frameStats[DOOR_STAT_PASSES]++;
		openPass = PassState.Screen;
		stencilReference = 0;
		passViews = [0, 0, 0, 0, 0];
		passWidth = swapchain.width;
		passHeight = swapchain.height;
		current = -1;
	}
}

export function doorEndPass(): void {
	if (openPass == PassState.None) { stop("endPass with no pass open"); }
	stopInComputePass("endPass");
	pass.end();
	openPass = PassState.None;
	passViews = [0, 0, 0, 0, 0];
	current = -1;
}

import { frameEnd, screenHook } from "./frameCommit";

// The frame's end as the door's contract has it: submit, then the registered hooks and the present.
export function doorCommit(): void {
	doorSubmitFrame();
	frameEnd();
}

export function doorSubmitFrame(): void {
	stopOnOpenPass("commit");
	when (!js) {
		if (screenTurn != 0) {
			screenHook();
			stopOnOpenPass("commit after the screen hook");
			screenTurn = 0;
		}
	}
	if (timerState() == GPU_TIMER_ON) { timerFrameEnd(frameEncoder()); }
	device.queue.submit(frameEncoder().finish());
	encoder = { id: 0 };
	for (const id of retiredUniformGroups) { ({ id } as GPUBindGroup).destroy(); }
	retiredUniformGroups.length = 0;
	for (const id of retiredUniformRings) { ({ id } as GPUBuffer).destroy(); }
	retiredUniformRings.length = 0;
	uniformSlotRings = [0, 0, 0, 0, 0, 0, 0, 0];
	frameStats[DOOR_STAT_UNIFORM_RING_BYTES] = uniformCursor;
	uniformCursor = 0;
	endFrameStats();
}

export function doorPassState(): int32 { return openPass as int32; }

export function doorPassAttachesView(view: uint32): boolean {
	if (view == 0 || openPass != PassState.Target) { return false; }
	for (const attached of passViews) { if (attached == view) { return true; } }
	return false;
}

// ---- queries ----

export function doorFormatRenderable(format: int32): boolean {
	const pixelFormat = format as PixelFormat;
	if (pixelFormat == PixelFormat.None || pixelFormat == PixelFormat.Default) {
		stop("formatRenderable was asked about PixelFormat " + pixelFormat.toString() +
			", which names no one format");
	}
	if (device.id == 0) { stop("formatRenderable was asked before gfxSetup made the device"); }
	return device.isRenderable(textureFormatOf(pixelFormat));
}

function pixelFormatOf(format: GPUTextureFormat | null, role: string): PixelFormat {
	if (format == null) { return PixelFormat.None; }
	return match (format) {
		"rgba8unorm" => PixelFormat.Rgba8,
		"depth32float" => PixelFormat.Depth,
		"bgra8unorm" => PixelFormat.Bgra8,
		"depth24plus-stencil8" => PixelFormat.DepthStencil,
		"rgba16float" => PixelFormat.Rgba16f,
		_ => {
			stop("the environment's default " + role + " is " + format +
				", which PixelFormat does not name");
		},
	};
}

function environment(): GPUCanvasConfiguration {
	if (device.id == 0) { stop("a screen layout was resolved before gfxSetup made the device"); }
	return device.getCanvasConfiguration();
}

export function doorEnvironmentColorFormat(): PixelFormat {
	return pixelFormatOf(environment().format, "color format");
}

export function doorEnvironmentDepthFormat(): PixelFormat {
	return pixelFormatOf(environment().depthFormat, "depth format");
}

export function doorEnvironmentSampleCount(): int32 { return environment().sampleCount; }
export function doorFrameIndex(): uint32 { return device.frameIndex(); }

function doorOwnedBuffers(): int32 { return (uniformRing.isAlive() ? 1 : 0) + timerBufferCount(); }

export function doorLiveBuffers(): int32 {
	return device.liveCounts().buffers - doorOwnedBuffers();
}
export function doorLiveImages(): int32 { return device.liveCounts().textures; }
export function doorLiveViews(): int32 { return device.liveCounts().views; }
export function doorLiveSamplers(): int32 { return device.liveCounts().samplers; }
export function doorLiveShaders(): int32 { return device.liveCounts().shaderModules; }
export function doorLivePipelines(): int32 { return device.liveCounts().pipelines; }

export function doorBackendName(): string { return device.getAdapterInfo().backend; }
export function doorDeviceName(): string { return device.getAdapterInfo().device; }
export function doorOriginTopLeft(): int32 { return device.getAdapterInfo().originTopLeft ? 1 : 0; }
export function doorDepthZeroToOne(): boolean { return device.getAdapterInfo().depthZeroToOne; }

test "door tables hold one entry per member of the enum that indexes them" {
	assert CULL_MODES.length as int32 == (Face.Front as int32) + 1;
	assert COMPARE_FUNCTIONS.length as int32 == (Compare.LessEqual as int32) + 1;
	assert BLEND_FACTORS.length as int32 == (Blend.OneMinusDestinationColor as int32) + 1;
	assert ALPHA_BLEND_FACTORS.length as int32 == BLEND_FACTORS.length as int32;
	assert BLEND_OPERATIONS.length as int32 == (Operation.Max as int32) + 1;
	assert FILTERS.length as int32 == (FilterMode.Linear as int32) + 1;
	assert WRAPS.length as int32 == (Wrap.Mirror as int32) + 1;
	assert LOAD_OPS.length as int32 == (LoadAction.DontCare as int32) + 1;
	assert STORE_OPS.length as int32 == (StoreAction.DontCare as int32) + 1;
}

test "the binding words of doorWords.ms agree with the slot counts" {
	assert VIEW_SLOTS == DOOR_BINDING_SAMPLER - DOOR_BINDING_VIEW;
	assert SAMPLER_SLOTS == DOOR_BINDING_LENGTH - DOOR_BINDING_SAMPLER;
	assert DOOR_BINDING_INDEX_BUFFER == GPU_MAX_VERTEX_BUFFERS;
}

test "a pass names a view per color attachment and one for depth" {
	assert PASS_VIEW_SLOTS == DOOR_MAX_COLOR_ATTACHMENTS + 1;
}

test "doorFrameStat answers each stat from its own slot of the previous frame" {
	resetStats();
	for (let i = 0; i < DOOR_STAT_PER_FRAME_COUNT; i++) { frameStats[i] = (i as int64) + 1; }
	endFrameStats();
	for (let i = 0; i < DOOR_STAT_PER_FRAME_COUNT; i++) {
		assert doorFrameStat(i) == (i as int64) + 1;
		assert frameStats[i] == 0;
	}
	resetStats();
}

test "the door ordinals stay the numbers the C layers use" {
	assert (PixelFormat.None as int32) == 0;
	assert (PixelFormat.Rgba8 as int32) == 2;
	assert (PixelFormat.Depth as int32) == 3;
	assert (PixelFormat.Bgra8 as int32) == 4;
	assert (PixelFormat.DepthStencil as int32) == 5;
	assert (PixelFormat.R8 as int32) == 7;
	assert (PassState.None as int32) == 0;
	assert (PassState.Target as int32) == 1;
	assert (PassState.Screen as int32) == 2;
	assert DOOR_STAT_DRAWS == 0;
	assert DOOR_STAT_PIPELINES == 1;
	assert DOOR_STAT_PASSES == 2;
	assert DOOR_STAT_BUFFER_BYTES == 3;
	assert DOOR_STAT_IMAGE_BYTES == 4;
	assert DOOR_STAT_UNIFORM_APPLIES == 5;
	assert DOOR_STAT_UNIFORM_RING_BYTES == 6;
	assert DOOR_STAT_PIPELINE_CHANGES == 7;
	assert DOOR_STAT_RESIDENT_BUFFER_BYTES == 8;
	assert DOOR_STAT_RESIDENT_IMAGE_BYTES == 9;
	assert DOOR_STAT_RESIDENT_TARGET_BYTES == 10;
	assert DOOR_STAT_COUNT == 11;
	assert DOOR_BUFFER_VERTEX == 1;
	assert DOOR_BUFFER_INDEX == 2;
	assert (DOOR_BUFFER_STORAGE & (DOOR_BUFFER_VERTEX | DOOR_BUFFER_INDEX)) == 0;
	assert (PassState.Compute as int32) == 3;
}
