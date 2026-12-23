import {
	vulkanAdapterDriverVersion,
	vulkanAdapterLimit,
	vulkanAdapterIsCpu,
	vulkanAdapterName,
	vulkanCmdInsertLabel,
	vulkanCmdPopLabel,
	vulkanCmdPushLabel,
	vulkanCmdTimestamp,
	vulkanDeviceFeatures,
	vulkanDeviceReady,
	vulkanFormatOptimalFeatures,
	vulkanQueryPoolCreate,
	vulkanSwapchainTarget,
	vulkanTimestampPeriod,
	vulkanTimestampValidBits,
} from "./vulkan.h";
import { TextureRecord, ViewRecord, put, slotOf, vacate } from "../pool.ms";
import * as resources from "./resources";
import * as pass from "./pass";
import * as pipelines from "./pipeline";
import { ResourceError, commanded } from "./status";
import { FRAMES_IN_FLIGHT, FrameRing, beginFrame, endFrame, newFrameRing, openFrames } from "./frame";
import { closedBuffers, computeBuffer, frameAcquireSemaphore, frameAcquired, frameUsed, queueFrameMs } from "./queue";
import { QUERY_TIMESTAMP, formatInfo } from "./conv";
import {
	KeptPipelines,
	noKeptPipelines,
	openKeptPipelines,
	pipelineMade,
	quietEnough,
	takePipelines,
} from "./pipelineCache";
import { askPipeline, giveUpPipelines, pipelineWaits, startAskedPipelines as startWarming } from "./warmPipelines";
import { writeKept, writeKeptOnPool } from "../keptFile";
import {
	GPU_MAX_STAGE_BINDINGS,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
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
	GPUTextureView,
	GPUTextureViewDescriptor,
	featureBit,
	stop,
} from "../types.ms";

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

const LIMIT_TEXTURE_DIMENSION_1D: int32 = 0;
const LIMIT_TEXTURE_DIMENSION_2D: int32 = 1;
const LIMIT_TEXTURE_DIMENSION_3D: int32 = 2;
const LIMIT_TEXTURE_ARRAY_LAYERS: int32 = 3;
const LIMIT_BIND_GROUPS: int32 = 4;
const LIMIT_SAMPLED_TEXTURES_PER_STAGE: int32 = 5;
const LIMIT_SAMPLERS_PER_STAGE: int32 = 6;
const LIMIT_STORAGE_BUFFERS_PER_STAGE: int32 = 7;
const LIMIT_STORAGE_TEXTURES_PER_STAGE: int32 = 8;
const LIMIT_UNIFORM_BUFFERS_PER_STAGE: int32 = 9;
const LIMIT_UNIFORM_BUFFER_BINDING_SIZE: int32 = 10;
const LIMIT_STORAGE_BUFFER_BINDING_SIZE: int32 = 11;
const LIMIT_VERTEX_BUFFERS: int32 = 12;
const LIMIT_VERTEX_ATTRIBUTES: int32 = 13;
const LIMIT_COLOR_ATTACHMENTS: int32 = 14;
const LIMIT_WORKGROUP_SIZE_X: int32 = 15;
const LIMIT_WORKGROUP_SIZE_Y: int32 = 16;
const LIMIT_WORKGROUP_SIZE_Z: int32 = 17;
const LIMIT_WORKGROUP_INVOCATIONS: int32 = 18;
const LIMIT_WORKGROUPS_PER_DIMENSION: int32 = 19;
const LIMIT_UNIFORM_OFFSET_ALIGNMENT: int32 = 20;
const LIMIT_STORAGE_OFFSET_ALIGNMENT: int32 = 21;
const INT32_LIMIT: int64 = 2147483647;

const FORMAT_FEATURE_COLOR_ATTACHMENT: uint32 = 0x80;
const FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND: uint32 = 0x100;
const FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT: uint32 = 0x200;
const FORMAT_FEATURE_FILTER_LINEAR: uint32 = 0x1000;

export const BACKEND = "vulkan";

export function beginUse(): void {}
export function endUse(): void {}

let natives: resources.VulkanResources = resources.closedResources();
let programs: pipelines.VulkanPipelines = pipelines.openPipelines();
let renderPasses: pass.RenderPassCache = pass.newRenderPassCache();
let ring: FrameRing = newFrameRing(0);
let kept: KeptPipelines = noKeptPipelines();

// Mali's driver keeps nothing between runs (34 pipelines: 2.0 s, 17 ms from the file); desktop drivers have a cache of their own.
// The app's working folder is its files folder (bridgeAndroidApp.c enterFilesDir).
function keptPipelinesPath(): string {
	when (android) {
		return "vulkanPipelines.cache";
	} else {
		return "";
	}
}

@noinline function stopOnResource(call: string, error: ResourceError): never {
	match (error) {
		ResourceError.DeviceLost => stop(`vulkan: ${call} lost the device; recovering it needs the Vulkan window host, not built yet`),
		ResourceError.OutOfMemory => stop(`vulkan: ${call} ran out of device memory`),
	};
}

function ran(call: string, result: Result<void, ResourceError>): void {
	if (!result.ok) { stopOnResource(call, result.error); }
}

@noinline function refuseOcclusion(): never {
	stop("vulkan: occlusion queries are not built on Vulkan yet; only timestamp query sets are");
}

let queryPools: Vec<uint64> = [0];
let passEnd: GPUPassTimestampWrites = { querySet: { id: 0 }, beginningOfPassWriteIndex: -1, endOfPassWriteIndex: -1 };

let deviceName: string = "";

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device !== null || environment.context !== null) {
		stop("vulkan: requestDevice adopts the device vulkanDeviceCreate opened; NativeEnvironment.device and .context stay null");
	}
	commanded(vulkanDeviceReady());
	deviceName = vulkanAdapterName() as string;
	openStores();
	openPipelineCache();
	return { id: 1, queue: { id: 1 } };
}

function openStores(): void {
	natives = resources.openResources();
	programs = pipelines.openPipelines();
	renderPasses = pass.newRenderPassCache();
}

function openPipelineCache(): void {
	const opened = openKeptPipelines(keptPipelinesPath());
	if (!opened.ok) { stopOnResource("the pipeline cache", opened.error); }
	kept = opened.value;
}

export function adoptSwapchain(color: uint32, depth: uint32): void {
	resources.adoptSwapchain(natives, color, depth);
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	const info = formatInfo(format, natives.depthStencil, "formatRenderable format");
	const features = vulkanFormatOptimalFeatures(info.native);
	return (features & (info.depth ? FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT : FORMAT_FEATURE_COLOR_ATTACHMENT)) != 0;
}

export function shutdown(): void {
	giveUpPipelines();
	deviceName = "";
	closePipelineCache();
	closePrograms();
	retireQuerySets();
	dropFrames();
	closeStores();
}

function closePipelineCache(): void {
	if (kept.grew && kept.path != "") { writeKept(kept.path, takePipelines(kept), vulkanAdapterDriverVersion()); }
	kept = noKeptPipelines();
}

function closePrograms(): void { pipelines.closePipelines(programs); }

function retireQuerySets(): void {
	for (const pool of queryPools) {
		if (pool != 0) { resources.retire(natives, resources.RetiredKind.QueryPool, pool, resources.NO_ALLOCATION); }
	}
	queryPools = [0];
}

function dropFrames(): void { ring = newFrameRing(0); }

function closeStores(): void {
	if (renderPasses.work != 0) { resources.retire(natives, resources.RetiredKind.QueryPool, renderPasses.work, resources.NO_ALLOCATION); }
	const closed = resources.closeResources(natives);
	pass.closeRenderPasses(renderPasses);
	renderPasses = pass.newRenderPassCache();
	natives = resources.closedResources();
	if (!closed.ok) { stopOnResource("destroy", closed.error); }
}

export function beginWindowFrame(): void {
	if (ring.serials.length == 0) {
		const opened = openFrames(natives, FRAMES_IN_FLIGHT);
		if (!opened.ok) { stopOnResource("the window's frame ring", opened.error); }
		ring = opened.value;
	}
	const begun = beginFrame(natives, ring);
	if (!begun.ok) { stopOnResource("the window's frame", begun.error); }
}

export function acquireSemaphore(): uint64 {
	return frameAcquireSemaphore(natives.commandQueue);
}

export function imageAcquired(): void {
	frameAcquired(natives.commandQueue);
}

// The quarter turn (VkSwapchainCreateInfoKHR.preTransform) of the canvas getCurrentTexture hands out next.
export function turnCanvas(degrees: int32): void { natives.canvasTurn = degrees; }

export function endWindowFrame(image: uint64, present: uint64): void {
	if (image != 0) { resources.presentSwapchain(natives, image); }
	const ended = endFrame(natives, ring, present);
	if (!ended.ok) { stopOnResource("the window's frame", ended.error); }
}

// Whether the open window frame has work of its own, submitted or still to submit.
export function windowFrameUsed(): boolean { return frameUsed(natives.commandQueue); }

// GPU time of the window frames finished since the last call, 0 where the device cannot tell.
export function takeWindowFrameMs(): float64 { return queueFrameMs(natives.commandQueue); }

// Once per frame the host offers, drawn or not, so a still screen counts as quiet too.
export function keepQuietPipelines(): void {
	if (quietEnough(kept)) { writeKeptOnPool(kept.path, takePipelines(kept), vulkanAdapterDriverVersion()); }
}

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "vulkan", originTopLeft: true, device: deviceName,
		isFallbackAdapter: vulkanAdapterIsCpu() == 1,
	};
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	ran("createBuffer", resources.createBuffer(natives, id, descriptor));
}

export function destroyBuffer(buffer: GPUBuffer): void {
	resources.destroyBuffer(natives, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	ran("writeBuffer", resources.writeBuffer(natives, buffer, offset, data));
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	ran("createTexture", resources.createTexture(natives, texture, descriptor));
}

export function destroyTexture(texture: GPUTexture): void {
	resources.destroyTexture(natives, texture.id);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	ran("writeTexture", resources.writeTexture(natives, destination, data, layout, size));
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	ran("createView", resources.createView(natives, view, descriptor));
}

export function destroyView(view: GPUTextureView): void {
	resources.destroyView(natives, view.id);
}

export function screenPassBegins(): void {
	ran("getCurrentTexture", resources.screenPass(natives));
}

export function submittedSerial(): uint64 { return natives.commandQueue.submitted; }

// The command buffers behind the one being recorded, not submitted yet.
export function closedCommandBuffers(): int32 { return closedBuffers(natives.commandQueue); }

export function emptyPassWorked(): boolean { return renderPasses.workSpent; }

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.resolveView !== null) {
		stop("vulkan: the backend owns the multisampled canvas and resolves it into renderView; NativeSwapchain.resolveView stays null");
	}
	if (swapchain.depthStencilView !== null) {
		stop("vulkan: the backend owns the swapchain depth; NativeSwapchain.depthStencilView stays null");
	}
	if (swapchain.renderView === null) { stop("vulkan: NativeSwapchain.renderView is null"); }
	let image: uint64 = 0;
	let view: uint64 = 0;
	screenPassBegins();
	commanded(vulkanSwapchainTarget(swapchain.renderView, image, view));
	ran("getCurrentTexture", resources.acquireSwapchain(natives, swapchain.width, swapchain.height, image, view));
}

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	ran("createSampler", resources.createSampler(natives, id, descriptor));
}

export function destroySampler(sampler: GPUSampler): void {
	resources.destroySampler(natives, sampler.id);
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	ran("createShaderModule", pipelines.createShaderModule(programs, natives, id, descriptor));
}

export function destroyShaderModule(module: GPUShaderModule): void {
	pipelines.destroyShaderModule(programs, natives, module.id);
}

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	ran("createRenderPipeline", pipelines.createRenderPipeline(programs, natives, renderPasses, id, descriptor));
	pipelineMade(kept);
}

export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	const words = pipelines.pipelineWords(programs, natives, renderPasses, descriptor);
	if (!words.ok) { stopOnResource("askRenderPipeline", words.error); }
	return askPipeline(words.value);
}

export function startAskedPipelines(): void { startWarming(); }

export function renderPipelineWaits(ticket: int32): boolean { return pipelineWaits(ticket); }

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	pipelines.destroyPipeline(programs, natives, pipeline.id);
}

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	ran("createBindGroup", pipelines.createBindGroup(programs, natives, id, descriptor));
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	pipelines.destroyBindGroup(programs, natives, bindGroup.id);
}

export function createCommandEncoder(): GPUCommandEncoder { return { id: 1 }; }

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	const submitted = resources.callerSubmit(natives);
	if (!submitted.ok) { stopOnResource("submit", submitted.error); }
	resources.frameSubmitted(natives, submitted.value);
	const collected = resources.collect(natives);
	if (!collected.ok) { stopOnResource("submit", collected.error); }
}

function beginTimestamps(writes: GPUPassTimestampWrites): void {
	if (writes.querySet.id != 0 && writes.beginningOfPassWriteIndex >= 0) {
		commanded(vulkanCmdTimestamp(queryPools[slotOf(writes.querySet.id)], writes.beginningOfPassWriteIndex as uint32, 0));
	}
	passEnd = writes;
}

function endTimestamps(): void {
	if (passEnd.querySet.id != 0 && passEnd.endOfPassWriteIndex >= 0) {
		commanded(vulkanCmdTimestamp(queryPools[slotOf(passEnd.querySet.id)], passEnd.endOfPassWriteIndex as uint32, 1));
	}
	passEnd.querySet = { id: 0 };
}

export function beginRenderPass(encoder: GPUCommandEncoder, descriptor: GPURenderPassDescriptor, extent: GPUExtent3D): GPURenderPassEncoder {
	beginTimestamps(descriptor.timestampWrites);
	ran("beginRenderPass", pass.beginRenderPass(natives, renderPasses, descriptor, extent));
	pipelines.beginBindings(programs, false);
	return { id: 1 };
}

export function endPass(): void {
	pass.endRenderPass(renderPasses, programs.bound.drew);
	ran("endPass", resources.flushAhead(natives));
	endTimestamps();
	resources.settle(natives);
	ran("endPass", resources.passEnded(natives));
}

export function setPipeline(pipeline: GPURenderPipeline): void {
	pipelines.setPipeline(programs, pipeline.id);
}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	pipelines.setVertexBuffer(natives, slot, buffer, offset);
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	pipelines.setIndexBuffer(natives, buffer, format, offset);
}

export function setBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	pipelines.setBindGroup(programs, index);
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	pipelines.setScissorRect(natives.passTurn, x, y, width, height);
}

export function setViewport(x: float32, y: float32, width: float32, height: float32, minDepth: float32, maxDepth: float32): void {
	pipelines.setViewport(natives.passTurn, x, y, width, height, minDepth, maxDepth);
}

export function setBlendConstant(color: GPUColor): void {
	pipelines.setBlendConstant(color);
}

export function setStencilReference(reference: uint32): void {
	pipelines.setStencilReference(reference);
}

export function draw(vertexCount: int32, instanceCount: int32, firstVertex: int32, firstInstance: int32): void {
	pipelines.draw(programs, natives, vertexCount, instanceCount, firstVertex, firstInstance);
}

export function drawIndexed(indexCount: int32, instanceCount: int32, firstIndex: int32, baseVertex: int32, firstInstance: int32): void {
	pipelines.drawIndexed(programs, natives, indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	pipelines.multiDrawIndexedIndirect(programs, natives, buffer, offset, drawCount);
}

export function copyBufferToBuffer(source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	ran("copyBufferToBuffer", resources.copyBufferToBuffer(natives, source, sourceOffset, destination, destinationOffset, size));
}

export function copyTextureToBuffer(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyBufferInfo, size: GPUExtent3D): void {
	ran("copyTextureToBuffer", resources.copyTextureToBuffer(natives, source, destination, size));
}

export function copyBufferToTexture(source: GPUTexelCopyBufferInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	ran("copyBufferToTexture", resources.copyBufferToTexture(natives, source, destination, size));
}

export function copyTextureToTexture(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	ran("copyTextureToTexture", resources.copyTextureToTexture(natives, source, destination, size));
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	ran("mapAsync", resources.mapAsync(natives, buffer));
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	const read = resources.readMapped(natives, buffer, offset, length);
	if (!read.ok) { stopOnResource("getMappedRange", read.error); }
	return read.value;
}

export function writeMappedRange<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	ran("writeMappedRange", resources.writeMapped(natives, buffer, offset, data));
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	ran("createComputePipeline", pipelines.createComputePipeline(programs, id, descriptor));
	pipelineMade(kept);
}

export function beginComputePass(encoder: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	resources.settle(natives);
	commanded(computeBuffer(natives.commandQueue));
	beginTimestamps(descriptor.timestampWrites);
	pipelines.beginBindings(programs, true);
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	pipelines.setPipeline(programs, pipeline.id);
}

export function setComputeBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	pipelines.setBindGroup(programs, index);
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	ran("dispatchWorkgroups", pipelines.dispatchWorkgroups(programs, natives, x, y, z));
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	ran("dispatchWorkgroupsIndirect", pipelines.dispatchWorkgroupsIndirect(programs, natives, buffer, offset));
}

export function endComputePass(): void {
	endTimestamps();
	resources.settle(natives);
}

function capped(limit: int32, ceiling: int64): int32 {
	return Math.min(vulkanAdapterLimit(limit), ceiling) as int32;
}

export function limits(): GPUSupportedLimits {
	return {
		maxTextureDimension1D: capped(LIMIT_TEXTURE_DIMENSION_1D, INT32_LIMIT),
		maxTextureDimension2D: capped(LIMIT_TEXTURE_DIMENSION_2D, INT32_LIMIT),
		maxTextureDimension3D: capped(LIMIT_TEXTURE_DIMENSION_3D, INT32_LIMIT),
		maxTextureArrayLayers: capped(LIMIT_TEXTURE_ARRAY_LAYERS, INT32_LIMIT),
		maxBindGroups: capped(LIMIT_BIND_GROUPS, (GPU_RESOURCE_GROUP + 1) as int64),
		maxSampledTexturesPerShaderStage: capped(LIMIT_SAMPLED_TEXTURES_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxSamplersPerShaderStage: capped(LIMIT_SAMPLERS_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxStorageBuffersPerShaderStage: capped(LIMIT_STORAGE_BUFFERS_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxStorageBuffersInVertexStage: capped(LIMIT_STORAGE_BUFFERS_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxStorageTexturesPerShaderStage: capped(LIMIT_STORAGE_TEXTURES_PER_STAGE, GPU_MAX_STAGE_BINDINGS as int64),
		maxUniformBuffersPerShaderStage: capped(LIMIT_UNIFORM_BUFFERS_PER_STAGE, GPU_MAX_UNIFORM_BLOCKS as int64),
		maxUniformBufferBindingSize: vulkanAdapterLimit(LIMIT_UNIFORM_BUFFER_BINDING_SIZE),
		maxStorageBufferBindingSize: vulkanAdapterLimit(LIMIT_STORAGE_BUFFER_BINDING_SIZE),
		maxVertexBuffers: capped(LIMIT_VERTEX_BUFFERS, GPU_MAX_VERTEX_BUFFERS as int64),
		maxVertexAttributes: capped(LIMIT_VERTEX_ATTRIBUTES, GPU_MAX_VERTEX_ATTRIBUTES as int64),
		maxColorAttachments: capped(LIMIT_COLOR_ATTACHMENTS, GPU_MAX_COLOR_ATTACHMENTS as int64),
		maxComputeWorkgroupSizeX: capped(LIMIT_WORKGROUP_SIZE_X, INT32_LIMIT),
		maxComputeWorkgroupSizeY: capped(LIMIT_WORKGROUP_SIZE_Y, INT32_LIMIT),
		maxComputeWorkgroupSizeZ: capped(LIMIT_WORKGROUP_SIZE_Z, INT32_LIMIT),
		maxComputeInvocationsPerWorkgroup: capped(LIMIT_WORKGROUP_INVOCATIONS, INT32_LIMIT),
		maxComputeWorkgroupsPerDimension: capped(LIMIT_WORKGROUPS_PER_DIMENSION, INT32_LIMIT),
		minUniformBufferOffsetAlignment: capped(LIMIT_UNIFORM_OFFSET_ALIGNMENT, INT32_LIMIT),
		minStorageBufferOffsetAlignment: capped(LIMIT_STORAGE_OFFSET_ALIGNMENT, INT32_LIMIT),
	};
}

function formatFeatures(format: GPUTextureFormat): uint32 {
	return vulkanFormatOptimalFeatures(formatInfo(format, natives.depthStencil, "features format").native);
}

export function features(): GPUSupportedFeatures {
	let bits: uint32 = 0;
	const float32 = formatFeatures("r32float") & formatFeatures("rg32float") & formatFeatures("rgba32float");
	if ((float32 & FORMAT_FEATURE_FILTER_LINEAR) != 0) { bits |= featureBit("float32-filterable"); }
	if ((float32 & FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND) != 0) { bits |= featureBit("float32-blendable"); }
	const renderable = FORMAT_FEATURE_COLOR_ATTACHMENT | FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND;
	if ((formatFeatures("rg11b10ufloat") & renderable) == renderable) { bits |= featureBit("rg11b10ufloat-renderable"); }
	if (vulkanTimestampValidBits() != 0) { bits |= featureBit("timestamp-query"); }
	bits |= vulkanDeviceFeatures() & (featureBit("indirect-first-instance") | featureBit("depth-clip-control") | featureBit("polygon-mode-line")
		| featureBit("texture-compression-bc") | featureBit("texture-compression-etc2") | featureBit("texture-compression-astc"));
	return { bits: bits };
}

export function pushDebugGroup(label: string): void {
	commanded(vulkanCmdPushLabel(label));
}

export function popDebugGroup(): void {
	commanded(vulkanCmdPopLabel());
}

export function insertDebugMarker(label: string): void {
	commanded(vulkanCmdInsertLabel(label));
}

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	const kind: string = descriptor.type ?? "";
	if (kind != "timestamp") { refuseOcclusion(); }
	let pool: uint64 = 0;
	commanded(vulkanQueryPoolCreate(QUERY_TIMESTAMP, descriptor.count as uint32, pool));
	put(queryPools, id, pool);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	resources.retire(natives, resources.RetiredKind.QueryPool, queryPools[slotOf(querySet.id)], resources.NO_ALLOCATION);
	vacate(queryPools, querySet.id);
}

export function resolveQuerySet(querySet: GPUQuerySet, firstQuery: int32, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	ran("resolveQuerySet", resources.copyQueryResults(natives, queryPools[slotOf(querySet.id)], firstQuery, queryCount, destination, destinationOffset));
}

export function timestampPeriod(): float32 {
	return vulkanTimestampPeriod();
}

export function beginOcclusionQuery(queryIndex: int32): void {
	refuseOcclusion();
}

export function endOcclusionQuery(): void {
	refuseOcclusion();
}
