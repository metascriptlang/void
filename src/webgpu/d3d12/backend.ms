import {
	dx12AdapterDescribe,
	dx12AdapterDescription,
	dx12AdapterIsSoftware,
	dx12ClearDepthStencil,
	dx12ClearRenderTarget,
	dx12CommandSignatureCreate,
	dx12DepthStencilView,
	dx12DeviceCreate,
	dx12Dispatch,
	dx12Draw,
	dx12DrawIndexed,
	dx12Event,
	dx12ExecuteIndirect,
	dx12FormatSupport,
	dx12InfoDrain,
	dx12PointerBits,
	dx12QueryBegin,
	dx12QueryEnd,
	dx12QueryHeapCreate,
	dx12QueueCreate,
	dx12Release,
	dx12RemovedReason,
	dx12RenderTargetView,
	dx12ResolveSubresource,
	dx12SetBlendFactor,
	dx12SetIndexBuffer,
	dx12SetPipelineState,
	dx12SetRenderTargets,
	dx12SetName,
	dx12SetScissorRect,
	dx12SetStencilReference,
	dx12SetVertexBuffer,
	dx12SetViewport,
	dx12SubmitPresent,
	dx12TearingSupported,
	dx12TimestampFrequency,
} from "./d3d12.h";
import { formatInfo } from "./conv.ms";
import {
	TextureRecord,
	ViewRecord,
	bindGroupRecords,
	bufferRecords,
	pipelineRecords,
	put,
	slotOf,
	textureRecords,
	vacate,
	viewRecords,
} from "../pool.ms";
import {
	DX12_OK,
	FRAMES_IN_FLIGHT,
	FrameRing,
	NativeError,
	checked,
	closeFrames,
	closedFrames,
	drainSubmits,
	openFrames,
	retire,
	stop,
	stopOnNative,
	submit as submitFrame,
	waitIdle,
	waitSerial,
} from "./frame.ms";
import { COMMITTED, HeapKind, heapCount } from "./memory.ms";
import * as descriptor from "./descriptor.ms";
import * as resources from "./resources.ms";
import * as pipeline from "./pipeline.ms";
import * as surface from "./surface.ms";
import { SubresourceRange, flushTransitions, countDispatch, settledAt, transition, transitionRange, untrack } from "./tracker.ms";
import { boundFacts, occlusionQueryIndex, occlusionSetId, renderPassOpen } from "../validate.ms";
import {
	GPU_MAX_STAGE_BINDINGS,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_DRAW_INDEXED_INDIRECT_STRIDE,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	GPUAdapterInfo,
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBuffer,
	GPUBufferDescriptor,
	GPUColor,
	GPUCommandBuffer,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPUComputePipelineDescriptor,
	GPUDevice,
	GPUExtent3D,
	GPUIndexFormat,
	GPUPassTimestampWrites,
	GPUQuerySet,
	GPUQuerySetDescriptor,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUSampler,
	GPUSamplerDescriptor,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	featureBit,
} from "../types.ms";

export struct NativeEnvironment {
	device: Ptr<void> | null;
	context: Ptr<void> | null;
	colorFormat: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
	warp: boolean;
	debug: boolean;
}
export struct NativeSwapchain {
	width: int32;
	height: int32;
	sampleCount: int32;
	renderView: Ptr<void> | null;
	resolveView: Ptr<void> | null;
	depthStencilView: Ptr<void> | null;
}

const MAX_TEXTURE_DIMENSION_1D = 16384;
const MAX_TEXTURE_DIMENSION_2D = 16384;
const MAX_TEXTURE_DIMENSION_3D = 2048;
const MAX_TEXTURE_ARRAY_LAYERS = 2048;
const MAX_STAGE_SHADER_RESOURCES = 128;
const MAX_STAGE_SAMPLERS = 16;
const MAX_STAGE_UNORDERED_ACCESS_VIEWS = 8;
const MAX_ROOT_CONSTANT_BUFFERS = 8;
const MAX_UNIFORM_BUFFER_BINDING_SIZE: int64 = 65536;
// D3D12 documents no limit: Dawn assumes 2 GiB, and 2^28 on a Qualcomm adapter, whose raw buffers address
// no more (PhysicalDeviceD3D12.cpp:427-435 @da6952f30, which spares Adreno 8xx).
const MAX_STORAGE_BUFFER_BINDING_SIZE: int64 = 2147483648;
const QUALCOMM_STORAGE_BUFFER_BINDING_SIZE: int64 = 268435456;
const QUALCOMM_ACPI: uint32 = 0x4D4F4351;
const MAX_WORKGROUP_SIZE_X = 1024;
const MAX_WORKGROUP_SIZE_Y = 1024;
const MAX_WORKGROUP_SIZE_Z = 64;
const MAX_WORKGROUP_INVOCATIONS = 1024;
const MAX_DISPATCH_GROUPS = 65535;
const UNIFORM_OFFSET_ALIGNMENT = 256;
const STORAGE_OFFSET_ALIGNMENT = 256;
const FORMAT_SUPPORT1_RENDER_TARGET: uint32 = 0x4000;
const FORMAT_SUPPORT1_BLENDABLE: uint32 = 0x8000;
const FORMAT_SUPPORT1_DEPTH_STENCIL: uint32 = 0x10000;
const FORMAT_SUPPORT1_SHADER_SAMPLE: uint32 = 0x200;
const STATE_VERTEX_AND_CONSTANT_BUFFER: uint32 = 0x1;
const STATE_INDEX_BUFFER: uint32 = 0x2;
const STATE_PRESENT: uint32 = 0;
const STATE_RENDER_TARGET: uint32 = 0x4;
const STATE_DEPTH_WRITE: uint32 = 0x10;
const STATE_INDIRECT_ARGUMENT: uint32 = 0x200;
const STATE_RESOLVE_DEST: uint32 = 0x1000;
const STATE_RESOLVE_SOURCE: uint32 = 0x2000;
const DXGI_ERROR_DEVICE_REMOVED: int32 = 0x887A0005 as int32;
const DXGI_R16_UINT: int32 = 57;
const DXGI_R32_UINT: int32 = 42;
const VIEW_2D: int32 = 0;
const VIEW_2D_ARRAY: int32 = 1;
const VIEW_3D: int32 = 4;
const CLEAR_DEPTH: int32 = 1;
const CLEAR_STENCIL: int32 = 2;
const EVENT_BEGIN: int32 = 0;
const EVENT_END: int32 = 1;
const EVENT_MARKER: int32 = 2;
const ARGUMENT_DRAW_INDEXED: int32 = 1;
const ARGUMENT_DISPATCH: int32 = 2;
const DISPATCH_INDIRECT_STRIDE: uint32 = 12;
const QUERY_HEAP_OCCLUSION: int32 = 0;
const QUERY_HEAP_TIMESTAMP: int32 = 1;
const QUERY_OCCLUSION: int32 = 0;
const QUERY_TIMESTAMP: int32 = 2;
const QUERY_BYTES: uint64 = 8;
const NANOSECONDS: uint64 = 1000000000;

export const BACKEND = "d3d12";

export function beginUse(): void {}
export function endUse(): void {}

let device: uint64 = 0;
let adapter: uint64 = 0;
let queue: uint64 = 0;
let ring: FrameRing = closedFrames();
let natives: resources.Resources = resources.closedResources();
let descriptors: descriptor.Descriptors = descriptor.closedDescriptors();
let layouts: Vec<descriptor.PipelineLayout> = [descriptor.NO_LAYOUT];
let encoding = false;
let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;
let shaders: Vec<pipeline.ShaderNative> = [pipeline.NO_SHADER];
let pipelines: Vec<pipeline.PipelineNative> = [pipeline.NO_PIPELINE];
let drawIndexedSignature: uint64 = 0;
let dispatchSignature: uint64 = 0;
let surfaces: Vec<surface.Swapchain> = [];
let surfaceCount: uint32 = 0;
struct Canvas {
	depth: resources.TextureNative;
	msaa: resources.TextureNative;
	width: int32;
	height: int32;
	samples: int32;
}

const NO_CANVAS: Canvas = { depth: resources.NO_TEXTURE, msaa: resources.NO_TEXTURE, width: 0, height: 0, samples: 0 };
let canvases: Vec<Canvas> = [];
let canvasMsaa: resources.TextureNative = resources.NO_TEXTURE;
let setupSamples: int32 = 1;
let removed = false;

struct QuerySetNative {
	heap: uint64;
	timestamp: boolean;
}

const NO_QUERY_SET: QuerySetNative = { heap: 0, timestamp: false };
let querySets: Vec<QuerySetNative> = [NO_QUERY_SET];

struct PassState {
	colorViews: uint32[GPU_MAX_COLOR_ATTACHMENTS];
	resolveViews: uint32[GPU_MAX_COLOR_ATTACHMENTS];
	labeled: boolean;
	timestampSet: uint32;
	timestampEnd: int32;
	vertexDirty: boolean;
	indexDirty: boolean;
}

struct BufferUse {
	native: uint64;
	address: uint64;
	base: uint64;
	size: int64;
}

let pass: PassState = { labeled: false };

@noinline function stopOnFrame(call: string, error: NativeError): never {
	match (error) {
		NativeError.DeviceRemoved => stop(`${call} lost the device, removed for 0x${(removedReason() as uint32).toString(16)}; only a removal that Present reports recovers`),
		NativeError.OutOfMemory => stop(`${call} ran out of memory`),
	};
}

function commanded(code: int32): void {
	if (code != DX12_OK) { stopOnNative(); }
}

function opened(call: string): void {
	if (device == 0) { stop(`${call} before requestDevice opened the D3D12 device`); }
}

let deviceName: string = "";

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device !== null || environment.context !== null) {
		stop("requestDevice opens its own ID3D12Device; NativeEnvironment.device and .context stay null");
	}
	if (device != 0) { stop("requestDevice while a D3D12 device is open; destroy that device first"); }
	openDevice(environment.warp, environment.debug);
	holdSamples(environment.sampleCount);
	openSignatures();
	deviceName = adapterDescription();
	return { id: 1, queue: { id: 1 } };
}

function openDevice(warp: boolean, debug: boolean): void {
	let made: uint64 = 0;
	let chosen: uint64 = 0;
	commanded(dx12DeviceCreate(warp ? 1 : 0, debug ? 1 : 0, made, chosen));
	device = made;
	adapter = chosen;
	removed = false;
	let direct: uint64 = 0;
	commanded(dx12QueueCreate(device, direct));
	queue = direct;
	const frames = openFrames(device, queue, FRAMES_IN_FLIGHT);
	if (!frames.ok) { stopOnFrame("requestDevice", frames.error); }
	ring = frames.value;
	natives = resources.openResources(device, FRAMES_IN_FLIGHT);
	const heaps = descriptor.openDescriptors(device);
	if (!heaps.ok) { stopOnFrame("requestDevice", heaps.error); }
	descriptors = heaps.value;
}

function openSignatures(): void {
	drawIndexedSignature = commandSignature(ARGUMENT_DRAW_INDEXED, GPU_DRAW_INDEXED_INDIRECT_STRIDE as uint32);
	dispatchSignature = commandSignature(ARGUMENT_DISPATCH, DISPATCH_INDIRECT_STRIDE);
}

function closeSignatures(): void {
	dx12Release(drawIndexedSignature);
	dx12Release(dispatchSignature);
	drawIndexedSignature = 0;
	dispatchSignature = 0;
}

function commandSignature(argument: int32, stride: uint32): uint64 {
	let signature: uint64 = 0;
	commanded(dx12CommandSignatureCreate(device, argument, stride, signature));
	return signature;
}

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	const info = formatInfo(textureRecords.record(color).format, "NativeEnvironment.colorFormat");
	put(natives.textures, color, { native: 0, placement: COMMITTED, info: info, tracked: resources.NO_TRACKING, target: resources.NO_TARGET });
	if (depth != 0) { put(natives.textures, depth, resources.NO_TEXTURE); }
}

export function removedReason(): int32 {
	opened("removedReason");
	let reason: int32 = 0;
	commanded(dx12RemovedReason(device, reason));
	return reason;
}

function surfaceAt(id: uint32, call: string): int32 {
	for (let i: int32 = 0; i < surfaces.length; i++) {
		if (surfaces[i].id == id) { return i; }
	}
	stop(`${call} on d3d12 surface ${id}, which openSurface did not open or which was closed`);
}

@noinline function stopOnExtent(call: string, width: int32, height: int32): never {
	stop(`${call} at ${width}x${height}, which is not a drawable size`);
}

export function openSurface(window: uint64, composition: boolean, width: int32, height: int32, presentMode: int32): uint32 {
	if (device == 0) { stop("openSurface before requestDevice opened the D3D12 device"); }
	if (width <= 0 || height <= 0) { stopOnExtent("openSurface", width, height); }
	const format = natives.textures[slotOf(swapchainColor)].info.renderTarget;
	if (!surface.flipFormat(format)) {
		const canvas: string = textureRecords.record(swapchainColor).format;
		stop(`a flip swapchain cannot present the canvas format '${canvas}'`);
	}
	let tearing: int32 = 0;
	if (presentMode == surface.PRESENT_MODE_IMMEDIATE) { commanded(dx12TearingSupported(adapter, tearing)); }
	const made = surface.openSwapchain(natives.tracker, adapter, queue, window, composition, width, height, format, surface.planPresent(presentMode, tearing != 0));
	if (!made.ok) { stopOnFrame("openSurface", made.error); }
	surfaceCount += 1;
	let chain = made.value;
	chain.id = surfaceCount;
	ran("openSurface", targetBuffers(chain));
	surfaces.push(chain);
	canvases.push(NO_CANVAS);
	ran("openSurface", sizeCanvas(surfaces.length - 1, width, height, setupSamples));
	return chain.id;
}

export function surfaceWaitable(id: uint32): uint64 { return surfaces[surfaceAt(id, "surfaceWaitable")].waitable; }

export function surfaceNative(id: uint32): uint64 { return surfaces[surfaceAt(id, "surfaceNative")].native; }

export function surfaceWidth(id: uint32): int32 { return surfaces[surfaceAt(id, "surfaceWidth")].width; }

export function surfaceHeight(id: uint32): int32 { return surfaces[surfaceAt(id, "surfaceHeight")].height; }

function unbindBackBuffer(): void {
	const color = slotOf(swapchainColor);
	natives.textures[color].native = 0;
	natives.textures[color].tracked = resources.NO_TRACKING;
	natives.textures[color].target = resources.NO_TARGET;
}

function targetBuffers(ref chain: surface.Swapchain): Result<void, NativeError> {
	const info = natives.textures[slotOf(swapchainColor)].info;
	for (const buffer of chain.buffers) { chain.targets.push(try descriptor.makeAttachment(descriptors, buffer, info, false)); }
	return Result.ok(null);
}

function untargetBuffers(ref chain: surface.Swapchain): void {
	for (const target of chain.targets) { descriptor.freeAttachment(descriptors, false, target); }
	chain.targets.length = 0;
}

function untarget(native: resources.TextureNative): void {
	if (native.target != resources.NO_TARGET) { descriptor.freeAttachment(descriptors, native.info.depth, native.target); }
}

@noinline function stopOnUnsubmitted(call: string, id: uint32): never {
	stop(`${call} on surface ${id} while its back buffer holds drawing that was not submitted`);
}

function checkSubmitted(chain: surface.Swapchain, call: string): void {
	for (const tracked of chain.tracked) {
		if (!settledAt(natives.tracker, tracked, STATE_PRESENT)) { stopOnUnsubmitted(call, chain.id); }
	}
}

export function fitSurface(id: uint32, width: int32, height: int32): void {
	const at = surfaceAt(id, "fitSurface");
	if (surface.fits(surfaces[at], width, height)) { return; }
	if (width <= 0 || height <= 0) { stopOnExtent("fitSurface", width, height); }
	checkSubmitted(surfaces[at], "fitSurface");
	unbindBackBuffer();
	idleSerial();
	untargetBuffers(surfaces[at]);
	ran("fitSurface", surface.resizeSwapchain(natives.tracker, surfaces[at], width, height));
	ran("fitSurface", targetBuffers(surfaces[at]));
	ran("fitSurface", sizeCanvas(at, width, height, canvases[at].samples));
}

export function presentSurface(id: uint32, modal: boolean): int32 {
	const at = surfaceAt(id, "presentSurface");
	if (removed) { return DXGI_ERROR_DEVICE_REMOVED; }
	checkSubmitted(surfaces[at], "presentSurface");
	const call = surface.presentCall(surfaces[at].plan, modal);
	commanded(dx12SubmitPresent(surfaces[at].native, call.interval, call.flags));
	return 0;
}

export function submitFailed(): uint64 { return ring.submitFailed; }

export function closeSurface(id: uint32): void {
	const at = surfaceAt(id, "closeSurface");
	drained("closeSurface");
	if (!removed) {
		checkSubmitted(surfaces[at], "closeSurface");
		idleSerial();
	}
	unbindBackBuffer();
	releaseCanvas(at);
	untargetBuffers(surfaces[at]);
	surface.closeSwapchain(natives.tracker, surfaces[at]);
	surfaces.splice(at, 1);
	canvases.splice(at, 1);
}

function releaseCanvas(at: int32): void {
	const canvas = canvases[at];
	untarget(canvas.depth);
	untarget(canvas.msaa);
	if (canvas.depth.native != 0) {
		if (natives.textures[slotOf(swapchainDepth)].native == canvas.depth.native) { put(natives.textures, swapchainDepth, resources.NO_TEXTURE); }
		retire(ring, canvas.depth.native);
		untrack(natives.tracker, canvas.depth.tracked);
	}
	if (canvas.msaa.native != 0) {
		if (canvasMsaa.native == canvas.msaa.native) { canvasMsaa = resources.NO_TEXTURE; }
		retire(ring, canvas.msaa.native);
		untrack(natives.tracker, canvas.msaa.tracked);
	}
	canvases[at] = NO_CANVAS;
}

function sizeCanvas(at: int32, width: int32, height: int32, samples: int32): Result<void, NativeError> {
	if (canvases[at].width == width && canvases[at].height == height && canvases[at].samples == samples) { return Result.ok(null); }
	releaseCanvas(at);
	if (swapchainDepth != 0) {
		let record: TextureRecord = textureRecords.record(swapchainDepth);
		record.width = width;
		record.height = height;
		record.sampleCount = samples;
		canvases[at].depth = try resources.makeTexture(natives, record);
		canvases[at].depth.target = try descriptor.makeAttachment(descriptors, canvases[at].depth.native, canvases[at].depth.info, samples > 1);
	}
	if (samples > 1) {
		let record: TextureRecord = textureRecords.record(swapchainColor);
		record.width = width;
		record.height = height;
		record.sampleCount = samples;
		record.usage = GPUTextureUsage.RENDER_ATTACHMENT as int32;
		canvases[at].msaa = try resources.makeTexture(natives, record);
		canvases[at].msaa.target = try descriptor.makeAttachment(descriptors, canvases[at].msaa.native, canvases[at].msaa.info, true);
	}
	canvases[at].width = width;
	canvases[at].height = height;
	canvases[at].samples = samples;
	return Result.ok(null);
}

function bindCanvas(at: int32): void {
	if (swapchainDepth != 0) { put(natives.textures, swapchainDepth, canvases[at].depth); }
	canvasMsaa = canvases[at].msaa;
}

function formatSupport(format: int32): uint32 {
	opened("formatSupport");
	let support1: uint32 = 0;
	let support2: uint32 = 0;
	commanded(dx12FormatSupport(device, format, support1, support2));
	return support1;
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	const info = formatInfo(format, "formatRenderable format");
	if (info.depth) { return (formatSupport(info.depthStencil) & FORMAT_SUPPORT1_DEPTH_STENCIL) != 0; }
	return (formatSupport(info.renderTarget) & FORMAT_SUPPORT1_RENDER_TARGET) != 0;
}

export function shutdown(): void {
	deviceName = "";
	if (surfaces.length > 0) { stop(`destroy while d3d12 surface ${surfaces[0].id} is open; close every surface first`); }
	dropSwapchain();
	drained("destroy");
	closeStores();
	dropPipelines();
	dropQuerySets();
	closeSignatures();
	dropEncoder();
	releaseDevice();
}

function holdSamples(count: int32): void { setupSamples = count == 0 ? 1 : count; }

function dropSwapchain(): void {
	canvasMsaa = resources.NO_TEXTURE;
	swapchainColor = 0;
	swapchainDepth = 0;
}

function closeStores(): void {
	const closed = closeFrames(ring, device);
	ring = closedFrames();
	if (!closed.ok && !(removed && closed.error == NativeError.DeviceRemoved)) { stopOnFrame("destroy", closed.error); }
	resources.closeResources(natives);
	descriptor.closeDescriptors(descriptors);
}

function releaseDevice(): void {
	dx12Release(queue);
	dx12Release(device);
	dx12Release(adapter);
	queue = 0;
	device = 0;
	adapter = 0;
}

function dropPipelines(): void {
	for (const layout of layouts) { dx12Release(layout.signature); }
	layouts = [descriptor.NO_LAYOUT];
	for (const native of pipelines) { dx12Release(native.state); }
	pipelines = [pipeline.NO_PIPELINE];
	shaders = [pipeline.NO_SHADER];
}

function dropQuerySets(): void { querySets = [NO_QUERY_SET]; }

function dropEncoder(): void { encoding = false; }

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "d3d12", originTopLeft: true, depthZeroToOne: true, device: deviceName,
		isFallbackAdapter: dx12AdapterIsSoftware() == 1,
	};
}

export function adapterDescription(): string {
	opened("adapterDescription");
	let vendorId: uint32 = 0;
	let deviceId: uint32 = 0;
	commanded(dx12AdapterDescribe(adapter, vendorId, deviceId));
	return dx12AdapterDescription() as string;
}

export function idleSerial(): uint64 {
	opened("idleSerial");
	drained("idleSerial");
	const idle = waitIdle(ring, device);
	if (!idle.ok) { stopOnFrame("idleSerial", idle.error); }
	return idle.value;
}

export function executedAllocator(): uint64 { return ring.executed; }

export function frameAllocator(slot: int32): uint64 { return ring.allocators[slot]; }

export function retiredCount(): int32 { return ring.retired.length as int32; }

export function drainDebugMessages(): uint64 {
	opened("drainDebugMessages");
	let count: uint64 = 0;
	commanded(dx12InfoDrain(device, count));
	return count;
}

function ran(call: string, result: Result<void, NativeError>): void {
	if (!result.ok) { stopOnFrame(call, result.error); }
}

function drained(call: string): void {
	const settled = drainSubmits();
	if (settled.ok) { return; }
	if (settled.error != NativeError.DeviceRemoved) { stopOnFrame(call, settled.error); }
	noteRemoved();
}

function noteRemoved(): void { removed = true; }

function submitted(call: string): void {
	if (swapchainColor != 0 && natives.textures[slotOf(swapchainColor)].tracked != resources.NO_TRACKING) {
		transition(natives.tracker, natives.textures[slotOf(swapchainColor)].tracked, STATE_PRESENT);
	}
	const before = ring.submitted;
	const serial = submitFrame(ring, natives.tracker);
	if (!serial.ok) {
		if (serial.error != NativeError.DeviceRemoved || ring.submitted == before) { stopOnFrame(call, serial.error); }
		noteRemoved();
	}
	resources.resetUploads(natives, ring.slot());
	descriptor.beginFrame(descriptors, ring);
	resources.reclaim(natives, ring.completed);
	encoding = false;
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	opened("createBuffer");
	ran("createBuffer", resources.createBuffer(natives, ring, id, descriptor));
	setLabel(natives.buffers[slotOf(id)].native, descriptor.label);
}

function setLabel(object: uint64, label: string | null): void {
	if (label === null) { return; }
	commanded(dx12SetName(object, label));
}

export function destroyBuffer(buffer: GPUBuffer): void {
	resources.destroyBuffer(natives, ring, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	ran("writeBuffer", resources.writeBuffer(natives, ring, buffer, offset, data));
	if (renderPassOpen() && !natives.rotating(buffer)) { invalidateBindings(); }
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	opened("createTexture");
	ran("createTexture", resources.createTexture(natives, ring, texture));
	const slot = slotOf(texture.id);
	setLabel(natives.textures[slot].native, descriptor.label);
	if ((texture.usage & (GPUTextureUsage.RENDER_ATTACHMENT as int32)) != 0 && !texture.volume && texture.layers == 1 && texture.mipLevels == 1) {
		ran("createTexture", attachTexture(slot, texture.sampleCount > 1));
	}
}

function attachTexture(slot: int32, multisampled: boolean): Result<void, NativeError> {
	natives.textures[slot].target = try descriptor.makeAttachment(descriptors, natives.textures[slot].native, natives.textures[slot].info, multisampled);
	return Result.ok(null);
}

export function nativeTexture(texture: GPUTexture): uint64 { return natives.textures[slotOf(texture.id)].native; }

export function destroyTexture(texture: GPUTexture): void {
	untarget(natives.textures[slotOf(texture.id)]);
	resources.destroyTexture(natives, ring, texture.id);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	ran("writeTexture", resources.writeTexture(natives, ring, destination, data, layout, size));
	if (renderPassOpen()) { invalidateBindings(); }
}

export function createView(view: ViewRecord, viewDescriptor: GPUTextureViewDescriptor): void {
	opened("createView");
	ran("createView", descriptor.createView(descriptors, natives, view));
}

export function destroyView(view: GPUTextureView): void {
	descriptor.destroyView(descriptors, ring, view.id);
}

export function viewDescriptor(view: GPUTextureView): uint64 { return descriptors.viewHandle(view.id); }

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.resolveView !== null) {
		stop("the backend owns the multisampled canvas and resolves it into the back buffer; NativeSwapchain.resolveView stays null");
	}
	if (swapchain.depthStencilView !== null) {
		stop("the backend owns the swapchain depth; NativeSwapchain.depthStencilView stays null");
	}
	if (swapchain.renderView === null) { stop("NativeSwapchain.renderView is null; it carries the d3d12 surface id"); }
	let id: uint64 = 0;
	commanded(dx12PointerBits(swapchain.renderView, id));
	const at = surfaceAt(id as uint32, "getCurrentTexture");
	const chain = surfaces[at];
	if (!surface.fits(chain, swapchain.width, swapchain.height)) {
		stop(`getCurrentTexture at ${swapchain.width}x${swapchain.height} on surface ${id} of ${chain.width}x${chain.height}; fit the surface first`);
	}
	drained("getCurrentTexture");
	const index = surface.currentBuffer(chain);
	const color = slotOf(swapchainColor);
	const bound = natives.textures[color].tracked;
	if (bound != resources.NO_TRACKING && bound != chain.tracked[index]) {
		transition(natives.tracker, bound, STATE_PRESENT);
		if (!settledAt(natives.tracker, bound, STATE_PRESENT)) {
			stop(`getCurrentTexture on surface ${id} while another surface's back buffer holds drawing that was not submitted`);
		}
	}
	natives.textures[color].native = chain.buffers[index];
	natives.textures[color].tracked = chain.tracked[index];
	natives.textures[color].target = chain.targets[index];
	transition(natives.tracker, chain.tracked[index], STATE_RENDER_TARGET);
	ran("getCurrentTexture", sizeCanvas(at, swapchain.width, swapchain.height, swapchain.sampleCount == 0 ? 1 : swapchain.sampleCount));
	bindCanvas(at);
}

export function createSampler(id: uint32, samplerDescriptor: GPUSamplerDescriptor): void {
	opened("createSampler");
	ran("createSampler", descriptor.createSampler(descriptors, id, samplerDescriptor));
}

export function destroySampler(sampler: GPUSampler): void {
	descriptor.destroySampler(descriptors, sampler.id);
}

export function samplerDescriptor(sampler: GPUSampler): uint64 { return descriptors.samplerHandle(sampler.id); }

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	pipeline.createShaderModule(shaders, id, descriptor);
}

export function destroyShaderModule(module: GPUShaderModule): void {
	pipeline.destroyShaderModule(shaders, module.id);
}

// Pipelines are made at createRenderPipeline here, so no draw waits for one.
export function askRenderPipeline(_descriptor: GPURenderPipelineDescriptor): int32 { return 0; }

export function startAskedPipelines(): void {}

export function renderPipelineWaits(_ticket: int32): boolean { return false; }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	opened("createRenderPipeline");
	const shader = shaders[slotOf(descriptor.vertex.module.id)];
	adoptPipelineLayout(id, shader.bindings, false);
	ran("createRenderPipeline", pipeline.createRenderPipeline(pipelines, device, layouts[slotOf(id)].signature, shader, id, descriptor));
	setLabel(pipelines[slotOf(id)].state, descriptor.label);
}

export function destroyRenderPipeline(destroyed: GPURenderPipeline): void {
	retire(ring, pipelines[slotOf(destroyed.id)].state);
	vacate(pipelines, destroyed.id);
	releasePipelineLayout(destroyed.id);
}

export function adoptPipelineLayout(pipeline: uint32, bindings: Readonly<Span<GPUShaderBinding>>, compute: boolean): void {
	opened("createPipelineLayout");
	const layout = descriptor.createPipelineLayout(descriptors, bindings, compute);
	if (!layout.ok) { stopOnFrame("createPipelineLayout", layout.error); }
	put(layouts, pipeline, layout.value);
}

export function releasePipelineLayout(pipeline: uint32): void {
	retire(ring, layouts[slotOf(pipeline)].signature);
	vacate(layouts, pipeline);
}

export function createBindGroup(id: uint32, groupDescriptor: GPUBindGroupDescriptor): void {
	opened("createBindGroup");
	const pipeline = bindGroupRecords.record(id).pipeline;
	const layout = layouts[slotOf(pipeline)];
	if (layout.signature == 0) { stop(`createBindGroup: pipeline ${pipeline} has no d3d12 root signature`); }
	ran("createBindGroup", descriptor.createGroup(descriptors, natives, id, layout.shader, groupDescriptor));
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	descriptor.destroyGroup(descriptors, ring, bindGroup.id);
}

export function applyBindings(pipeline: uint32): void {
	ran("applyBindings", descriptor.applyBindings(descriptors, natives, ring, layouts[slotOf(pipeline)]));
}

export function descriptorStats(): descriptor.DescriptorStats { return descriptors.stats(); }

export function bufferHeapCount(): int32 { return natives.memory.heapCount(HeapKind.Buffers); }
export function textureHeapCount(): int32 { return natives.memory.heapCount(HeapKind.Textures); }

export function createCommandEncoder(): GPUCommandEncoder {
	opened("createCommandEncoder");
	encoding = true;
	return { id: 1 };
}

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	opened("submit");
	submitted("submit");
	ring.frames += 1;
}

export function beginRenderPass(encoder: GPUCommandEncoder, passDescriptor: GPURenderPassDescriptor, extent: GPUExtent3D): GPURenderPassEncoder {
	openPass(passDescriptor.label != null, passDescriptor.timestampWrites);
	let targets: uint64[GPU_MAX_COLOR_ATTACHMENTS] = [0];
	let targetCount: int32 = 0;
	for (let i: int32 = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = passDescriptor.colorAttachments[i];
		if (attachment.view.id == 0) { continue; }
		checkStoreOp(attachment.storeOp, i, "storeOp");
		targets[i] = attachmentTarget(attachment.view.id, attachment.depthSlice, false);
		targetCount = i + 1;
		pass.colorViews[i] = attachment.view.id;
		pass.resolveViews[i] = attachment.resolveTarget.id;
	}
	const depthAttachment = passDescriptor.depthStencilAttachment;
	let depth: uint64 = 0;
	let stencil = false;
	if (depthAttachment.view.id != 0) {
		stencil = natives.textures[textureRecords.slotIndex(viewRecords.record(depthAttachment.view.id).texture)].info.stencil;
		checkStoreOp(depthAttachment.depthStoreOp, -1, "depthStoreOp");
		if (stencil) { checkStoreOp(depthAttachment.stencilStoreOp, -1, "stencilStoreOp"); }
		depth = attachmentTarget(depthAttachment.view.id, 0, true);
	}
	commanded(flushTransitions(natives.tracker, ring.list));
	commanded(dx12SetRenderTargets(ring.list, targets[0], targetCount as uint32, depth));
	for (let i: int32 = 0; i < targetCount; i++) {
		if (pass.colorViews[i] == 0 || !isClear(passDescriptor.colorAttachments[i].loadOp, i, "loadOp")) { continue; }
		const color = passDescriptor.colorAttachments[i].clearValue;
		commanded(dx12ClearRenderTarget(ring.list, targets[i], color.r, color.g, color.b, color.a));
	}
	if (depth != 0) {
		const clearDepth = isClear(depthAttachment.depthLoadOp, -1, "depthLoadOp");
		const clearStencil = stencil && isClear(depthAttachment.stencilLoadOp, -1, "stencilLoadOp");
		const flags = (clearDepth ? CLEAR_DEPTH : 0) | (clearStencil ? CLEAR_STENCIL : 0);
		if (flags != 0) {
			commanded(dx12ClearDepthStencil(ring.list, depth, flags, depthAttachment.depthClearValue as float64, depthAttachment.stencilClearValue & 0xFF));
		}
	}
	commanded(dx12SetViewport(ring.list, 0.0, 0.0, extent.width as float64, extent.height as float64, 0.0, 1.0));
	commanded(dx12SetScissorRect(ring.list, 0, 0, extent.width, extent.height));
	commanded(dx12SetBlendFactor(ring.list, 0.0, 0.0, 0.0, 0.0));
	commanded(dx12SetStencilReference(ring.list, 0));
	invalidateBindings();
	const label = passDescriptor.label;
	if (label != null) { commanded(dx12Event(ring.list, EVENT_BEGIN, label)); }
	return { id: 1 };
}

function invalidateBindings(): void {
	descriptors.bound.signature = 0;
	pass.vertexDirty = true;
	pass.indexDirty = true;
}

@noinline function stopOnUnboundSwapchain(texture: uint32): never {
	stop(`a render pass on swapchain GPUTexture ${texture} before getCurrentTexture bound a back buffer`);
}

function attachedNative(texture: uint32, slot: int32): resources.TextureNative {
	const native = texture == swapchainColor && textureRecords.slots[slot].sampleCount > 1 ? canvasMsaa : natives.textures[slot];
	if (native.native == 0) { stopOnUnboundSwapchain(texture); }
	return native;
}

function attachmentTarget(view: uint32, depthSlice: int32, depthStencil: boolean): uint64 {
	const record = viewRecords.record(view);
	const t = textureRecords.slotIndex(record.texture);
	const texture = textureRecords.slots[t];
	const native = attachedNative(record.texture, t);
	const dimension = texture.volume ? VIEW_3D : (texture.layers > 1 ? VIEW_2D_ARRAY : VIEW_2D);
	const layer = texture.volume ? depthSlice : record.baseLayer;
	const multisampled = texture.sampleCount > 1 ? 1 : 0;
	const range: SubresourceRange = { baseMip: record.baseMip, mips: 1, baseLayer: texture.volume ? 0 : record.baseLayer, layers: 1 };
	transitionRange(natives.tracker, native.tracked, depthStencil ? STATE_DEPTH_WRITE : STATE_RENDER_TARGET, range);
	if (native.target != resources.NO_TARGET) { return descriptors.attachmentHandle(depthStencil, native.target); }
	const handle = depthStencil ? descriptor.depthStencilHandle(descriptors, ring) : descriptor.renderTargetHandle(descriptors, ring);
	if (!handle.ok) { stopOnFrame("beginRenderPass", handle.error); }
	if (depthStencil) {
		commanded(dx12DepthStencilView(device, native.native, native.info.depthStencil, dimension, multisampled, record.baseMip as uint32, layer as uint32, handle.value));
	} else {
		commanded(dx12RenderTargetView(device, native.native, native.info.renderTarget, dimension, multisampled, record.baseMip as uint32, layer as uint32, handle.value));
	}
	return handle.value;
}

function attachmentMember(index: int32, field: string): string {
	return index < 0 ? `depthStencilAttachment.${field}` : `colorAttachments[${index}].${field}`;
}

@noinline function stopOnAttachment(index: int32, field: string, value: string): never {
	stop(`GPURenderPassDescriptor ${attachmentMember(index, field)} '${value}' is not supported`);
}

function isClear(loadOp: string | null, index: int32, field: string): boolean {
	const name = loadOp ?? "";
	return match (name) {
		"clear" => true,
		"load" => false,
		_ => stopOnAttachment(index, field, name),
	};
}

function checkStoreOp(storeOp: string | null, index: int32, field: string): void {
	const name = storeOp ?? "";
	if (name != "store" && name != "discard") { stopOnAttachment(index, field, name); }
}

function subresourceOf(view: ViewRecord, texture: TextureRecord): uint32 {
	return (view.baseMip + view.baseLayer * texture.mipLevels) as uint32;
}

function resolveRange(view: ViewRecord): SubresourceRange {
	return { baseMip: view.baseMip, mips: 1, baseLayer: view.baseLayer, layers: 1 };
}

function resolveInto(
	source: resources.TextureNative,
	sourceView: ViewRecord,
	sourceTexture: TextureRecord,
	target: resources.TextureNative,
	targetView: ViewRecord,
	targetTexture: TextureRecord,
): void {
	transitionRange(natives.tracker, source.tracked, STATE_RESOLVE_SOURCE, resolveRange(sourceView));
	transitionRange(natives.tracker, target.tracked, STATE_RESOLVE_DEST, resolveRange(targetView));
	commanded(flushTransitions(natives.tracker, ring.list));
	commanded(dx12ResolveSubresource(
		ring.list,
		target.native,
		subresourceOf(targetView, targetTexture),
		source.native,
		subresourceOf(sourceView, sourceTexture),
		source.info.renderTarget,
	));
}

export function endPass(): void {
	for (let i: int32 = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (pass.colorViews[i] == 0) { continue; }
		const sourceView = viewRecords.record(pass.colorViews[i]);
		const s = textureRecords.slotIndex(sourceView.texture);
		const source = attachedNative(sourceView.texture, s);
		if (sourceView.texture == swapchainColor && textureRecords.slots[s].sampleCount > 1) {
			resolveInto(source, sourceView, textureRecords.slots[s], natives.textures[s], sourceView, textureRecords.slots[s]);
		}
		if (pass.resolveViews[i] == 0) { continue; }
		const targetView = viewRecords.record(pass.resolveViews[i]);
		const t = textureRecords.slotIndex(targetView.texture);
		resolveInto(source, sourceView, textureRecords.slots[s], attachedNative(targetView.texture, t), targetView, textureRecords.slots[t]);
	}
	closePass();
}

function openPass(labeled: boolean, writes: GPUPassTimestampWrites): void {
	if (writes.querySet.id != 0 && writes.beginningOfPassWriteIndex >= 0) { writeTimestamp(writes.querySet.id, writes.beginningOfPassWriteIndex); }
	pass = { labeled: labeled, timestampSet: writes.querySet.id, timestampEnd: writes.endOfPassWriteIndex };
}

function closePass(): void {
	if (pass.timestampSet != 0 && pass.timestampEnd >= 0) { writeTimestamp(pass.timestampSet, pass.timestampEnd); }
	if (pass.labeled) { commanded(dx12Event(ring.list, EVENT_END, "")); }
	pass = { labeled: false };
}

export function setPipeline(bound: GPURenderPipeline): void {
	const native = pipelines[slotOf(bound.id)];
	commanded(dx12SetPipelineState(ring.list, native.state, native.topology));
	pass.vertexDirty = true;
}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	pass.vertexDirty = true;
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	pass.indexDirty = true;
}

export function setBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	descriptor.setGroup(descriptors, index, bindGroup.id, dynamicOffsets);
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	commanded(dx12SetScissorRect(ring.list, x, y, x + width, y + height));
}

export function setViewport(x: float32, y: float32, width: float32, height: float32, minDepth: float32, maxDepth: float32): void {
	commanded(dx12SetViewport(ring.list, x as float64, y as float64, width as float64, height as float64, minDepth as float64, maxDepth as float64));
}

export function setBlendConstant(color: GPUColor): void {
	commanded(dx12SetBlendFactor(ring.list, color.r, color.g, color.b, color.a));
}

export function setStencilReference(reference: uint32): void {
	commanded(dx12SetStencilReference(ring.list, reference));
}

export function draw(vertexCount: int32, instanceCount: int32, firstVertex: int32, firstInstance: int32): void {
	if (instanceCount == 0) { return; }
	prepareDraw(false);
	commanded(dx12Draw(ring.list, vertexCount as uint32, instanceCount as uint32, firstVertex as uint32, firstInstance as uint32));
}

function usedBuffer(id: uint32, state: uint32): BufferUse {
	const b = bufferRecords.slotIndex(id);
	resources.useBuffer(natives, id, b, state);
	natives.buffers[b].lastUse = ring.recording();
	const base = natives.buffers[b].frameBase(ring);
	return { native: natives.buffers[b].native, address: natives.buffers[b].address + base, base: base, size: bufferRecords.slots[b].size };
}

function prepareDraw(indexed: boolean): void {
	const p = slotOf(boundFacts.pipeline);
	if (pass.vertexDirty) {
		const slots = pipelineRecords.record(boundFacts.pipeline).vertexSlots;
		for (let slot: int32 = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
			if ((slots & (1 << slot)) == 0) { continue; }
			const used = usedBuffer(boundFacts.vertexBuffers[slot], STATE_VERTEX_AND_CONSTANT_BUFFER);
			const offset = boundFacts.vertexOffsets[slot];
			commanded(dx12SetVertexBuffer(ring.list, slot as uint32, used.address + (offset as uint64), (used.size - offset) as uint32, pipelines[p].strides[slot] as uint32));
		}
		pass.vertexDirty = false;
	}
	if (indexed && pass.indexDirty) {
		const used = usedBuffer(boundFacts.indexBuffer, STATE_INDEX_BUFFER);
		const offset = boundFacts.indexOffset;
		commanded(dx12SetIndexBuffer(ring.list, used.address + (offset as uint64), (used.size - offset) as uint32, indexFormat(boundFacts.indexFormat!)));
		pass.indexDirty = false;
	}
	applyBindings(boundFacts.pipeline);
	commanded(flushTransitions(natives.tracker, ring.list));
}

@noinline function stopOnIndexFormat(format: string): never {
	stop(`GPUIndexFormat '${format}' is not supported`);
}

function indexFormat(format: GPUIndexFormat): int32 {
	const value: string = format;
	return match (value) {
		"uint16" => DXGI_R16_UINT,
		"uint32" => DXGI_R32_UINT,
		_ => stopOnIndexFormat(value),
	};
}

export function drawIndexed(indexCount: int32, instanceCount: int32, firstIndex: int32, baseVertex: int32, firstInstance: int32): void {
	if (instanceCount == 0) { return; }
	prepareDraw(true);
	commanded(dx12DrawIndexed(ring.list, indexCount as uint32, instanceCount as uint32, firstIndex as uint32, baseVertex, firstInstance as uint32));
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	if (drawCount == 0) { return; }
	const used = usedBuffer(buffer.id, STATE_INDIRECT_ARGUMENT);
	prepareDraw(true);
	commanded(dx12ExecuteIndirect(ring.list, drawIndexedSignature, drawCount as uint32, used.native, used.base + (offset as uint64)));
}

export function copyBufferToBuffer(source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	ran("copyBufferToBuffer", resources.copyBufferToBuffer(natives, ring, source, sourceOffset, destination, destinationOffset, size));
}

export function copyTextureToBuffer(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyBufferInfo, size: GPUExtent3D): void {
	ran("copyTextureToBuffer", resources.copyTextureToBuffer(natives, ring, source, destination, size));
}

export function copyBufferToTexture(source: GPUTexelCopyBufferInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	ran("copyBufferToTexture", resources.copyBufferToTexture(natives, ring, source, destination, size));
}

export function copyTextureToTexture(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	ran("copyTextureToTexture", resources.copyTextureToTexture(natives, ring, source, destination, size));
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	const lastUse = natives.lastUse(buffer);
	if (lastUse > ring.submitted) {
		if (encoding) {
			stop(`mapAsync: GPUBuffer ${buffer.id} has work that was not submitted while a command encoder records; submit the encoder first`);
		}
		submitted("mapAsync");
	}
	if (lastUse == 0) { return; }
	drained("mapAsync");
	const waited = waitSerial(ring, lastUse);
	if (!waited.ok) { stopOnFrame("mapAsync", waited.error); }
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	const read = resources.readMapped(natives, buffer, offset, length);
	if (!read.ok) { stopOnFrame("getMappedRange", read.error); }
	return read.value;
}

export function writeMappedRange<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	ran("writeMappedRange", resources.writeMapped(natives, buffer, offset, data));
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	opened("createComputePipeline");
	const shader = shaders[slotOf(descriptor.compute.module.id)];
	adoptPipelineLayout(id, shader.bindings, true);
	ran("createComputePipeline", pipeline.createComputePipeline(pipelines, device, layouts[slotOf(id)].signature, shader, id, descriptor));
	setLabel(pipelines[slotOf(id)].state, descriptor.label);
}

export function beginComputePass(encoder: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	openPass(descriptor.label != null, descriptor.timestampWrites);
	descriptors.bound.signature = 0;
	const label = descriptor.label;
	if (label != null) { commanded(dx12Event(ring.list, EVENT_BEGIN, label)); }
	return { id: 1 };
}

export function setComputePipeline(bound: GPUComputePipeline): void {
	commanded(dx12SetPipelineState(ring.list, pipelines[slotOf(bound.id)].state, 0));
}

export function setComputeBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	descriptor.setGroup(descriptors, index, bindGroup.id, dynamicOffsets);
}

function prepareDispatch(): void {
	descriptors.bound.dirty[GPU_UNIFORM_GROUP] = true;
	descriptors.bound.dirty[GPU_RESOURCE_GROUP] = true;
	applyBindings(boundFacts.pipeline);
	commanded(flushTransitions(natives.tracker, ring.list));
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	if (x == 0 || y == 0 || z == 0) { return; }
	prepareDispatch();
	commanded(dx12Dispatch(ring.list, x as uint32, y as uint32, z as uint32));
	countDispatch(natives.tracker);
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	const used = usedBuffer(buffer.id, STATE_INDIRECT_ARGUMENT);
	prepareDispatch();
	commanded(dx12ExecuteIndirect(ring.list, dispatchSignature, 1, used.native, used.base + (offset as uint64)));
	countDispatch(natives.tracker);
}

export function endComputePass(): void {
	closePass();
}

export function limits(): GPUSupportedLimits {
	let vendorId: uint32 = 0;
	let deviceId: uint32 = 0;
	commanded(dx12AdapterDescribe(adapter, vendorId, deviceId));
	return {
		maxTextureDimension1D: MAX_TEXTURE_DIMENSION_1D,
		maxTextureDimension2D: MAX_TEXTURE_DIMENSION_2D,
		maxTextureDimension3D: MAX_TEXTURE_DIMENSION_3D,
		maxTextureArrayLayers: MAX_TEXTURE_ARRAY_LAYERS,
		maxBindGroups: GPU_RESOURCE_GROUP + 1,
		maxSampledTexturesPerShaderStage: Math.min(MAX_STAGE_SHADER_RESOURCES, GPU_MAX_STAGE_BINDINGS),
		maxSamplersPerShaderStage: Math.min(MAX_STAGE_SAMPLERS, GPU_MAX_STAGE_BINDINGS),
		maxStorageBuffersPerShaderStage: Math.min(MAX_STAGE_UNORDERED_ACCESS_VIEWS, GPU_MAX_STAGE_BINDINGS),
		maxStorageBuffersInVertexStage: Math.min(MAX_STAGE_UNORDERED_ACCESS_VIEWS, GPU_MAX_STAGE_BINDINGS),
		maxStorageTexturesPerShaderStage: Math.min(MAX_STAGE_UNORDERED_ACCESS_VIEWS, GPU_MAX_STAGE_BINDINGS),
		maxUniformBuffersPerShaderStage: Math.min(MAX_ROOT_CONSTANT_BUFFERS, GPU_MAX_UNIFORM_BLOCKS),
		maxUniformBufferBindingSize: MAX_UNIFORM_BUFFER_BINDING_SIZE,
		maxStorageBufferBindingSize: vendorId == QUALCOMM_ACPI ? QUALCOMM_STORAGE_BUFFER_BINDING_SIZE : MAX_STORAGE_BUFFER_BINDING_SIZE,
		maxVertexBuffers: GPU_MAX_VERTEX_BUFFERS,
		maxVertexAttributes: GPU_MAX_VERTEX_ATTRIBUTES,
		maxColorAttachments: GPU_MAX_COLOR_ATTACHMENTS,
		maxComputeWorkgroupSizeX: MAX_WORKGROUP_SIZE_X,
		maxComputeWorkgroupSizeY: MAX_WORKGROUP_SIZE_Y,
		maxComputeWorkgroupSizeZ: MAX_WORKGROUP_SIZE_Z,
		maxComputeInvocationsPerWorkgroup: MAX_WORKGROUP_INVOCATIONS,
		maxComputeWorkgroupsPerDimension: MAX_DISPATCH_GROUPS,
		minUniformBufferOffsetAlignment: UNIFORM_OFFSET_ALIGNMENT,
		minStorageBufferOffsetAlignment: STORAGE_OFFSET_ALIGNMENT,
	};
}

function sampledSupport(format: GPUTextureFormat): uint32 {
	return formatSupport(formatInfo(format, "features format").shaderResource);
}

export function features(): GPUSupportedFeatures {
	opened("features");
	let bits: uint32 = 0;
	let frequency: uint64 = 0;
	if (dx12TimestampFrequency(queue, frequency) == DX12_OK) { bits |= featureBit("timestamp-query"); }
	const float32 = sampledSupport("r32float") & sampledSupport("rg32float") & sampledSupport("rgba32float");
	if ((float32 & FORMAT_SUPPORT1_SHADER_SAMPLE) != 0) { bits |= featureBit("float32-filterable"); }
	if ((float32 & FORMAT_SUPPORT1_BLENDABLE) != 0) { bits |= featureBit("float32-blendable"); }
	if ((sampledSupport("rg11b10ufloat") & FORMAT_SUPPORT1_RENDER_TARGET) != 0) { bits |= featureBit("rg11b10ufloat-renderable"); }
	bits |= featureBit("indirect-first-instance");
	bits |= featureBit("depth-clip-control");
	bits |= featureBit("polygon-mode-line");
	bits |= featureBit("texture-compression-bc");
	return { bits: bits };
}

export function pushDebugGroup(label: string): void {
	commanded(dx12Event(ring.list, EVENT_BEGIN, label));
}

export function popDebugGroup(): void {
	commanded(dx12Event(ring.list, EVENT_END, ""));
}

export function insertDebugMarker(label: string): void {
	commanded(dx12Event(ring.list, EVENT_MARKER, label));
}

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	opened("createQuerySet");
	const kind: string = descriptor.type ?? "";
	const made = makeQuerySet(kind == "timestamp", descriptor.count);
	if (!made.ok) { stopOnFrame("createQuerySet", made.error); }
	put(querySets, id, made.value);
	setLabel(made.value.heap, descriptor.label);
}

function makeQuerySet(timestamp: boolean, count: int32): Result<QuerySetNative, NativeError> {
	let heap: uint64 = 0;
	try checked(dx12QueryHeapCreate(device, timestamp ? QUERY_HEAP_TIMESTAMP : QUERY_HEAP_OCCLUSION, count as uint32, heap));
	return Result.ok({ heap: heap, timestamp: timestamp });
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	const set = querySets[slotOf(querySet.id)];
	retire(ring, set.heap);
	vacate(querySets, querySet.id);
}

function writeTimestamp(querySet: uint32, queryIndex: int32): void {
	commanded(dx12QueryEnd(ring.list, querySets[slotOf(querySet)].heap, QUERY_TIMESTAMP, queryIndex as uint32));
}

export function resolveQuerySet(querySet: GPUQuerySet, firstQuery: int32, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	const set = querySets[slotOf(querySet.id)];
	const kind = set.timestamp ? QUERY_TIMESTAMP : QUERY_OCCLUSION;
	ran("resolveQuerySet", resources.resolveQueries(natives, ring, set.heap, kind, firstQuery, queryCount, destination, destinationOffset));
}

export function timestampPeriod(): float32 {
	let frequency: uint64 = 0;
	commanded(dx12TimestampFrequency(queue, frequency));
	return ((NANOSECONDS as float64) / (frequency as float64)) as float32;
}

export function beginOcclusionQuery(queryIndex: int32): void {
	commanded(dx12QueryBegin(ring.list, querySets[slotOf(occlusionSetId())].heap, QUERY_OCCLUSION, queryIndex as uint32));
}

export function endOcclusionQuery(): void {
	commanded(dx12QueryEnd(ring.list, querySets[slotOf(occlusionSetId())].heap, QUERY_OCCLUSION, occlusionQueryIndex() as uint32));
}
