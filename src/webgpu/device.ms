import {
	GPUAdapterInfo,
	GPUCanvasConfiguration,
	GPULiveCounts,
	GPUTextureFormat,
	GPUBindGroup,
	GPUBindGroupEntry,
	GPUBindGroupDescriptor,
	GPUBindGroupLayout,
	GPUBuffer,
	GPUBufferDescriptor,
	GPUCommandBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPUComputePipelineDescriptor,
	GPUDevice,
	GPUFeatureName,
	GPUExtent3D,
	GPUIndexFormat,
	GPUMapMode,
	GPUQuerySet,
	GPUQuerySetDescriptor,
	GPUQueue,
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
	GPUExternalImage,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureView,
	GPUTextureViewDescriptor,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	GPUTextureUsage,
	GPUBufferUsage,
	timestampScaleOf,
	checkedDispatchIndirect,
	checkedMapAsync,
	checkedMappedRange,
	checkedUnmap,
	bindingKind,
	featureBit,
	stop,
	isCompressedFormat,
} from "./types.ms";
import {
	allocate,
	PipelineRecord,
	ShaderRecord,
	alive,
	bindGroupRecords,
	bufferRecords,
	free,
	layoutRecords,
	live,
	liveIds,
	pipelineRecords,
	querySetRecords,
	record,
	resetRecords,
	samplerRecords,
	shaderRecords,
	slotIndex,
	slotOf,
	store,
	textureRecords,
	viewRecords,
} from "./pool.ms";
import {
	AttachmentFacts,
	PASS_COMPUTE,
	PASS_RENDER,
	RenderPassFacts,
	attachOcclusionSet,
	attachmentFactsOf,
	cacheFeatures,
	cacheLimits,
	cachedFeatures,
	cachedLimits,
	checkedBeginOcclusion,
	checkedBeginPass,
	checkedBindGroupEntry,
	checkedBindGroupIndex,
	bindGroupRedundant,
	checkedBindGroupSet,
	checkedBuffer,
	checkedBufferToBuffer,
	checkedComputePipeline,
	checkedCopyBuffer,
	checkedCopyTexture,
	checkedCreateEncoder,
	checkedDispatch,
	checkedDrawCounted,
	checkedDrawIndirect,
	checkedDrawOffsets,
	checkedDrawRange,
	checkedDrawState,
	checkedEndOcclusion,
	checkedEndPass,
	checkedFinish,
	checkedInPass,
	checkedMarker,
	checkedOcclusionQuery,
	checkedOutsidePass,
	checkedPassQueries,
	checkedDispatchBound,
	checkedPipelineSet,
	checkedPopGroup,
	checkedPushGroup,
	checkedQuerySet,
	checkedRenderPass,
	checkedScissor,
	checkedRenderPassPipeline,
	checkedRenderPipeline,
	checkedResolveQueries,
	checkedSampler,
	checkedShaderModule,
	checkedShutdown,
	checkedTexture,
	checkedTextureToTexture,
	checkedViewRange,
	checkedViewport,
	checkedWriteBuffer,
	checkedWriteTexture,
	textureReadThisFrame,
	entryTexturesOf,
	isStripTopology,
	markBufferWritten,
	markBindGroupSet,
	markIndexSet,
	markOcclusionBegun,
	markOcclusionEnded,
	markPipelineSet,
	markVertexSet,
	markTimestampsWritten,
	resetEncoder,
	resetFrame,
	resolvedRenderPipeline,
	textureRecordOf,
	dynamicIndexOf,
	entryBuffersOf,
	markBufferRead,
	markBufferUsed,
	markLoadedAttachments,
	markTextureRead,
	dynamicRoomOf,
	groupOfKind,
	uniformEntryCount,
	vertexBufferRecordOf,
	vertexSlotsOf,
	advanceFrame,
	cacheCanvas,
	cachedCanvas,
	currentFrame,
} from "./validate.ms";
import { currentThread } from "./thread";

when (voidDummy) {
	import * as backend from "./dummy/backend.ms";
} else when (js && webgl2) {
	import * as backend from "./gl/backend.ms";
} else when (js) {
	import * as backend from "./js/backend";
} else when (voidVulkan) {
	import * as backend from "./vulkan/backend.ms";
} else when (android && !voidGles3) {
	import * as backend from "./vulkanOrGl/backend.ms";
} else when (webgpu) {
	import * as backend from "./wgpu/backend.ms";
} else when (windows && !voidGlCore) {
	import * as backend from "./d3d12/backend.ms";
} else when (voidGlCore || webgl2 || android || linux) {
	import * as backend from "./gl/backend.ms";
} else when (macos || ios) {
	import * as backend from "./metal/backend.ms";
}

when (!voidDummy && !js && (voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))) {
	import { timestampsToNanosecondsShaderModule } from "./timestampModules.ms";
}

export type GPUNativeEnvironment = backend.NativeEnvironment;
export type GPUNativeSwapchain = backend.NativeSwapchain;

let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

function reserveSwapchain(): void {
	const canvas = cachedCanvas();
	const depthFormat = canvas.depthFormat;
	swapchainColor = reserveSwapchainTexture(canvas.format, (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32));
	swapchainDepth = depthFormat == null ? 0 : reserveSwapchainTexture(depthFormat, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	backend.adoptSwapchain(swapchainColor, swapchainDepth);
}

let deviceThread: uint64 = 0;
let requested: GPUDevice = { id: 0, queue: { id: 0 } };
let timestampPipeline: uint32 = 0;
let timestampScale: uint32 = 0;
let timestampModule: uint32 = 0;

function forgetTimestampPipeline(): void {
	timestampPipeline = 0;
	timestampScale = 0;
	timestampModule = 0;
}

function convertTimestampsOn(device: GPUDevice): void {
	requested = device;
	forgetTimestampPipeline();
}

function enterDeviceThread(): void { deviceThread = currentThread(); }
function leaveDeviceThread(): void { deviceThread = 0; }

@noinline function stopOffThread(call: string): never {
	if (deviceThread == 0) { stop(`${call} with no device: requestDevice has not run, or GPUDevice.destroy ended it`); }
	stop(`${call} on thread ${currentThread()}; the device is called only from thread ${deviceThread}, where requestDevice ran`);
}

@inline function onDeviceThread(call: string): void {
	if (currentThread() != deviceThread) { stopOffThread(call); }
}

@inline function useDevice(call: string): void {
	onDeviceThread(call);
	backend.beginUse();
}

export function requestDevice(environment: GPUNativeEnvironment): GPUDevice {
	backend.beginUse();
	defer backend.endUse();
	enterDeviceThread();
	resetEncoder();
	resetFrame();
	resetRecords(backend.BACKEND);
	cacheCanvas(environment.colorFormat, environment.depthFormat, environment.sampleCount);
	const device = backend.setup(environment);
	convertTimestampsOn(device);
	cacheLimits(backend.limits());
	cacheFeatures(backend.features());
	reserveSwapchain();
	return device;
}

function reserveSwapchainTexture(format: GPUTextureFormat, usage: int32): uint32 {
	const textureId = allocate(textureRecords);
	const viewId = allocate(viewRecords);
	store(textureRecords, { id: textureId, format: format, usage: usage, sampleCount: 1, mipLevels: 1, layers: 1, swapchainView: viewId, readFrame: -1 });
	store(viewRecords, { id: viewId, texture: textureId, dimension: "2d", mipCount: 1, layerCount: 1, attachable: true, swapchain: true });
	return textureId;
}

export function destroy(this self: GPUDevice): void {
	useDevice("GPUDevice.destroy");
	defer backend.endUse();
	checkedShutdown();
	for (const id of querySetRecords.liveIds()) { destroy({ id: id } as GPUQuerySet); }
	for (const id of bindGroupRecords.liveIds()) { destroy({ id: id } as GPUBindGroup); }
	for (const id of pipelineRecords.liveIds()) { destroyPipeline(id); }
	for (const id of shaderRecords.liveIds()) { destroy({ id: id } as GPUShaderModule); }
	for (const id of samplerRecords.liveIds()) { destroy({ id: id } as GPUSampler); }
	for (const id of viewRecords.liveIds()) { discardView(id); }
	for (const id of textureRecords.liveIds()) { discardTexture(id); }
	for (const id of bufferRecords.liveIds()) { destroy({ id: id } as GPUBuffer); }
	backend.shutdown();
	resetEncoder();
	leaveDeviceThread();
	forgetTimestampPipeline();
}

function discardView(id: uint32): void {
	if (!viewRecords.slots[viewRecords.slotIndex(id)].swapchain) { backend.destroyView({ id: id }); }
	free(viewRecords, id);
}

function discardTexture(id: uint32): void {
	if (textureRecords.slots[textureRecords.slotIndex(id)].swapchainView == 0) { backend.destroyTexture({ id: id }); }
	free(textureRecords, id);
}

export function getAdapterInfo(this self: GPUDevice): GPUAdapterInfo { useDevice("GPUDevice.getAdapterInfo"); defer backend.endUse(); return backend.adapterInfo(); }

@inline export function createBuffer(this self: GPUDevice, descriptor: GPUBufferDescriptor): GPUBuffer {
	useDevice("GPUDevice.createBuffer");
	defer backend.endUse();
	checkedBuffer(descriptor.size, descriptor.usage);
	const id = allocate(bufferRecords);
	store(bufferRecords, { id: id, size: descriptor.size, usage: descriptor.usage, writtenFrame: -1, usedFrame: -1, transient: descriptor.transient });
	backend.createBuffer(id, descriptor);
	return { id: id };
}

@inline export function createTexture(this self: GPUDevice, descriptor: GPUTextureDescriptor): GPUTexture {
	useDevice("GPUDevice.createTexture");
	defer backend.endUse();
	checkedTexture(descriptor, cachedLimits());
	const id = allocate(textureRecords);
	store(textureRecords, textureRecordOf(id, descriptor));
	backend.createTexture(textureRecords.slots[slotOf(id)], descriptor);
	return { id: id };
}

@inline export function createSampler(this self: GPUDevice, descriptor: GPUSamplerDescriptor): GPUSampler {
	useDevice("GPUDevice.createSampler");
	defer backend.endUse();
	checkedSampler(descriptor);
	const id = allocate(samplerRecords);
	store(samplerRecords, { id: id, comparison: descriptor.compare != null });
	backend.createSampler(id, descriptor);
	return { id: id };
}

@inline export function createShaderModule(this self: GPUDevice, descriptor: GPUShaderModuleDescriptor): GPUShaderModule {
	useDevice("GPUDevice.createShaderModule");
	defer backend.endUse();
	checkedShaderModule(descriptor, cachedLimits());
	const id = allocate(shaderRecords);
	let record: ShaderRecord = {
		id: id,
		compute: descriptor.computeCode != "" || descriptor.computeBytecode.length > 0,
		readsInstanceIndex: descriptor.readsInstanceIndex,
		readsVertexIndex: descriptor.readsVertexIndex,
		attributes: descriptor.attributes,
	};
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kind = descriptor.bindings[i].kind;
		if (kind == null) { continue; }
		record.bindings[record.bindingCount] = {
			binding: descriptor.bindings[i].binding,
			kind: bindingKind(kind, shaderRecords.core.backend),
			size: descriptor.bindings[i].size,
			sampleType: descriptor.bindings[i].sampleType,
			samplerType: descriptor.bindings[i].samplerType,
			storageFormat: descriptor.bindings[i].storageFormat,
		};
		record.bindingCount += 1;
		record.groups |= 1 << groupOfKind(record.bindings[record.bindingCount - 1].kind);
	}
	store(shaderRecords, record);
	backend.createShaderModule(id, descriptor);
	return { id: id };
}

@inline export function createRenderPipeline(this self: GPUDevice, descriptor: GPURenderPipelineDescriptor): GPURenderPipeline {
	useDevice("GPUDevice.createRenderPipeline");
	defer backend.endUse();
	checkedRenderPipeline(descriptor);
	const shader = shaderRecords.record(descriptor.vertex.module.id);
	const id = allocate(pipelineRecords);
	let record: PipelineRecord = {
		id: id,
		shader: descriptor.vertex.module.id,
		vertexSlots: vertexSlotsOf(descriptor),
		groups: shader.groups,
		label: descriptor.label,
		readsInstanceIndex: shader.readsInstanceIndex,
		readsVertexIndex: shader.readsVertexIndex,
		strip: isStripTopology(descriptor.primitive.topology),
		stripIndexFormat: descriptor.primitive.stripIndexFormat,
	};
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) { record.vertexBuffers[b] = vertexBufferRecordOf(descriptor.vertex.buffers[b]); }
	store(pipelineRecords, record);
	backend.createRenderPipeline(id, resolvedRenderPipeline(descriptor));
	return { id: id };
}

// Asks for what createRenderPipeline(descriptor) will need to be compiled off this thread, where the
// backend can: the ticket renderPipelineWaits takes, 0 where the backend compiles at createRenderPipeline.
@inline export function askRenderPipeline(this self: GPUDevice, descriptor: GPURenderPipelineDescriptor): int32 {
	useDevice("GPUDevice.askRenderPipeline");
	defer backend.endUse();
	checkedRenderPipeline(descriptor);
	return backend.askRenderPipeline(resolvedRenderPipeline(descriptor));
}

// Starts compiling every pipeline asked for so far, in that order.
@inline export function startAskedPipelines(this self: GPUDevice): void { backend.startAskedPipelines(); }

@inline export function renderPipelineWaits(this self: GPUDevice, ticket: int32): boolean {
	return backend.renderPipelineWaits(ticket);
}

@inline export function createComputePipeline(this self: GPUDevice, descriptor: GPUComputePipelineDescriptor): GPUComputePipeline {
	useDevice("GPUDevice.createComputePipeline");
	defer backend.endUse();
	const id = allocate(pipelineRecords);
	store(pipelineRecords, {
		id: id,
		shader: descriptor.compute.module.id,
		groups: shaderRecords.slots[shaderRecords.slotIndex(descriptor.compute.module.id)].groups,
		label: descriptor.label,
		compute: true,
	});
	backend.createComputePipeline(id, descriptor);
	return { id: id };
}

@inline export function createBindGroup(this self: GPUDevice, descriptor: GPUBindGroupDescriptor): GPUBindGroup {
	useDevice("GPUDevice.createBindGroup");
	defer backend.endUse();
	const layout = layoutRecords.record(descriptor.layout.id);
	const group = layout.group;
	const shader = shaderRecords.record(pipelineRecords.slots[pipelineRecords.slotIndex(layout.pipeline)].shader);
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id != 0 || entry.textureView.id != 0 || entry.sampler.id != 0) { checkedBindGroupEntry(entry, group, shader); }
	}
	return storedBindGroup(descriptor);
}

function storedBindGroup(descriptor: GPUBindGroupDescriptor): GPUBindGroup {
	const layout = layoutRecords.record(descriptor.layout.id);
	const group = layout.group;
	const shader = shaderRecords.record(pipelineRecords.slots[pipelineRecords.slotIndex(layout.pipeline)].shader);
	const id = allocate(bindGroupRecords);
	store(bindGroupRecords, {
		id: id,
		group: group,
		pipeline: layout.pipeline,
		dynamicCount: group == GPU_UNIFORM_GROUP ? uniformEntryCount(descriptor) : 0,
		dynamicIndex: dynamicIndexOf(descriptor),
		dynamicRoom: group == GPU_UNIFORM_GROUP ? dynamicRoomOf(descriptor, shader) : [0],
		buffers: entryBuffersOf(descriptor),
		textures: entryTexturesOf(descriptor),
	});
	backend.createBindGroup(id, descriptor);
	return { id: id };
}

@inline export function createCommandEncoder(this self: GPUDevice): GPUCommandEncoder {
	useDevice("GPUDevice.createCommandEncoder");
	defer backend.endUse();
	checkedCreateEncoder();
	return backend.createCommandEncoder();
}

@inline export function createQuerySet(this self: GPUDevice, descriptor: GPUQuerySetDescriptor): GPUQuerySet {
	useDevice("GPUDevice.createQuerySet");
	defer backend.endUse();
	checkedQuerySet(descriptor, backend.features().has("timestamp-query"));
	const id = allocate(querySetRecords);
	const kind: string = descriptor.type ?? "";
	store(querySetRecords, { id: id, timestamp: kind == "timestamp", count: descriptor.count, state: new Array(descriptor.count), usedPass: new Array(descriptor.count) });
	backend.createQuerySet(id, descriptor);
	return { id: id };
}

@inline export function limits(this self: GPUDevice): GPUSupportedLimits { onDeviceThread("GPUDevice.limits"); return cachedLimits(); }
@inline export function features(this self: GPUDevice): GPUSupportedFeatures { onDeviceThread("GPUDevice.features"); return cachedFeatures(); }
@inline export function has(this self: GPUSupportedFeatures, name: GPUFeatureName): boolean { return (self.bits & featureBit(name)) != 0; }

export function createView(this self: GPUTexture, descriptor: GPUTextureViewDescriptor): GPUTextureView {
	useDevice("GPUTexture.createView");
	defer backend.endUse();
	const t = textureRecords.slotIndex(self.id);
	if (textureRecords.slots[t].swapchainView != 0) { return { id: textureRecords.slots[t].swapchainView }; }
	const range = checkedViewRange(descriptor, self.id, textureRecords.slots[t].mipLevels, textureRecords.slots[t].layers, textureRecords.slots[t].volume, textureRecords.slots[t].cube);
	const id = allocate(viewRecords);
	store(viewRecords, {
		id: id,
		texture: self.id,
		dimension: range.dimension,
		baseMip: range.baseMip,
		mipCount: range.mipCount,
		baseLayer: range.baseLayer,
		layerCount: range.layerCount,
		attachable: range.mipCount == 1 && range.layerCount == 1,
		swapchain: false,
	});
	backend.createView(viewRecords.slots[slotOf(id)], descriptor);
	return { id: id };
}

@inline export function getBindGroupLayout(this self: GPURenderPipeline, index: int32): GPUBindGroupLayout { onDeviceThread("GPURenderPipeline.getBindGroupLayout"); return layoutOf(self.id, index); }
@inline export function getBindGroupLayout(this self: GPUComputePipeline, index: int32): GPUBindGroupLayout { onDeviceThread("GPUComputePipeline.getBindGroupLayout"); return layoutOf(self.id, index); }

function checkedBoundGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	if (bindGroup.id == 0) { return; }
	checkedBindGroupSet(index, bindGroupRecords.slots[bindGroupRecords.slotIndex(bindGroup.id)], dynamicOffsets, cachedLimits().minUniformBufferOffsetAlignment as uint32);
}

function layoutOf(pipeline: uint32, index: int32): GPUBindGroupLayout {
	const p = pipelineRecords.slotIndex(pipeline);
	if (index != GPU_UNIFORM_GROUP && index != GPU_RESOURCE_GROUP) { stop(`getBindGroupLayout index '${index}' is not supported`); }
	if (pipelineRecords.slots[p].layouts[index] == 0) {
		const id = allocate(layoutRecords);
		store(layoutRecords, { id: id, pipeline: pipeline, group: index });
		pipelineRecords.slots[p].layouts[index] = id;
	}
	return { id: pipelineRecords.slots[p].layouts[index] };
}

function destroyPipeline(pipeline: uint32): void {
	const layouts = pipelineRecords.slots[pipelineRecords.slotIndex(pipeline)].layouts;
	backend.destroyRenderPipeline({ id: pipeline });
	for (let g = 0; g < 2; g++) { if (layouts[g] != 0) { free(layoutRecords, layouts[g]); } }
	free(pipelineRecords, pipeline);
}

@inline export function destroy(this self: GPUComputePipeline): void { useDevice("GPUComputePipeline.destroy"); defer backend.endUse(); destroyPipeline(self.id); }
@inline export function destroy(this self: GPURenderPipeline): void { useDevice("GPURenderPipeline.destroy"); defer backend.endUse(); destroyPipeline(self.id); }
@inline export function destroy(this self: GPUQuerySet): void {
	useDevice("GPUQuerySet.destroy");
	defer backend.endUse();
	backend.destroyQuerySet(self);
	free(querySetRecords, self.id);
}
@inline export function destroy(this self: GPUBuffer): void {
	useDevice("GPUBuffer.destroy");
	defer backend.endUse();
	backend.destroyBuffer(self);
	free(bufferRecords, self.id);
}
@inline export function destroy(this self: GPUTexture): void {
	useDevice("GPUTexture.destroy");
	defer backend.endUse();
	if (textureRecords.slots[textureRecords.slotIndex(self.id)].swapchainView != 0) { stop("the swapchain texture belongs to the platform"); }
	backend.destroyTexture(self);
	free(textureRecords, self.id);
}
@inline export function destroy(this self: GPUTextureView): void {
	useDevice("GPUTextureView.destroy");
	defer backend.endUse();
	if (viewRecords.slots[viewRecords.slotIndex(self.id)].swapchain) { return; }
	backend.destroyView(self);
	free(viewRecords, self.id);
}
@inline export function destroy(this self: GPUSampler): void {
	useDevice("GPUSampler.destroy");
	defer backend.endUse();
	backend.destroySampler(self);
	free(samplerRecords, self.id);
}
@inline export function destroy(this self: GPUShaderModule): void {
	useDevice("GPUShaderModule.destroy");
	defer backend.endUse();
	backend.destroyShaderModule(self);
	free(shaderRecords, self.id);
}
@inline export function destroy(this self: GPUBindGroup): void {
	useDevice("GPUBindGroup.destroy");
	defer backend.endUse();
	backend.destroyBindGroup(self);
	free(bindGroupRecords, self.id);
}

@inline export function size(this self: GPUBuffer): int64 { onDeviceThread("GPUBuffer.size"); return bufferRecords.slots[bufferRecords.slotIndex(self.id)].size; }
@inline export function width(this self: GPUTexture): int32 { onDeviceThread("GPUTexture.width"); return textureRecords.slots[textureRecords.slotIndex(self.id)].width; }
@inline export function height(this self: GPUTexture): int32 { onDeviceThread("GPUTexture.height"); return textureRecords.slots[textureRecords.slotIndex(self.id)].height; }
@inline export function usage(this self: GPUTexture): int32 { onDeviceThread("GPUTexture.usage"); return textureRecords.slots[textureRecords.slotIndex(self.id)].usage; }
@inline export function format(this self: GPUTexture): GPUTextureFormat { onDeviceThread("GPUTexture.format"); return textureRecords.slots[textureRecords.slotIndex(self.id)].format; }
@inline export function texture(this self: GPUTextureView): GPUTexture { onDeviceThread("GPUTextureView.texture"); return { id: viewRecords.slots[viewRecords.slotIndex(self.id)].texture }; }
@inline export function baseMipLevel(this self: GPUTextureView): int32 { onDeviceThread("GPUTextureView.baseMipLevel"); return viewRecords.slots[viewRecords.slotIndex(self.id)].baseMip; }

@inline export function writeBuffer<T>(this self: GPUQueue, buffer: GPUBuffer, bufferOffset: int64, data: Readonly<Span<T>>): void {
	useDevice("GPUQueue.writeBuffer");
	defer backend.endUse();
	if (data.length == 0) { return; }
	const bytes = (data.length as int64) * (sizeof T as int64);
	const index = bufferRecords.slotIndex(buffer.id);
	checkedWriteBuffer(index, bufferOffset, bytes);
	backend.writeBuffer(buffer, bufferOffset, data);
	markBufferWritten(index, bufferOffset, bytes);
}

@inline export function writeTexture<T>(
	this self: GPUQueue,
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	dataLayout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedWriteTexture(destination.texture.id, "writeTexture");
	backend.writeTexture(destination, data, dataLayout, size);
}

when (emcc && !voidDummy) {
	import { voidExternalImageLive, voidExternalImageWidth, voidExternalImageHeight } from "./externalImage.h";
	import { checkedExternalImageCopy } from "./validate.ms";

	export function copyExternalImageToTexture(this self: GPUQueue, source: GPUExternalImage, destination: GPUTexelCopyTextureInfo, copySize: GPUExtent3D): void {
		useDevice("GPUQueue.copyExternalImageToTexture");
		defer backend.endUse();
		if (voidExternalImageLive(source.id) == 0) { stop(`copyExternalImageToTexture from external image ${source.id}, which is closed or was never made`); }
		checkedExternalImageCopy(source.id, voidExternalImageWidth(source.id), voidExternalImageHeight(source.id), destination, copySize);
		checkedWriteTexture(destination.texture.id, "copyExternalImageToTexture");
		backend.copyExternalImageToTexture(source, destination, copySize);
	}
}

@inline export function submit(this self: GPUQueue, commandBuffer: GPUCommandBuffer): void {
	useDevice("GPUQueue.submit");
	defer backend.endUse();
	backend.submit(commandBuffer);
	advanceFrame();
}

@inline export function beginRenderPass(this self: GPUCommandEncoder, descriptor: GPURenderPassDescriptor): GPURenderPassEncoder {
	useDevice("GPUCommandEncoder.beginRenderPass");
	checkedBeginPass(PASS_RENDER);
	attachOcclusionSet(descriptor.occlusionQuerySet.id);
	checkedPassQueries("GPURenderPassDescriptor.timestampWrites", descriptor.timestampWrites, descriptor.occlusionQuerySet.id);
	fillPassFacts(descriptor);
	const pass = backend.beginRenderPass(self, descriptor, checkedRenderPass(descriptor, passFacts));
	markLoadedAttachments(descriptor);
	markTimestampsWritten(descriptor.timestampWrites);
	return pass;
}

let passFacts: RenderPassFacts = { depth: { texture: 0 } };

function fillPassFacts(descriptor: GPURenderPassDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		if (attachment.view.id != 0) { passFacts.colors[i] = attachmentFacts(attachment.view.id); }
		if (attachment.resolveTarget.id != 0) { passFacts.resolves[i] = attachmentFacts(attachment.resolveTarget.id); }
	}
	const depth = descriptor.depthStencilAttachment.view;
	if (depth.id != 0) { passFacts.depth = attachmentFacts(depth.id); }
}

function attachmentFacts(view: uint32): AttachmentFacts {
	const v = viewRecords.slotIndex(view);
	return attachmentFactsOf(viewRecords.slots[v], textureRecords.slots[textureRecords.slotIndex(viewRecords.slots[v].texture)]);
}

@inline export function beginComputePass(this self: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	useDevice("GPUCommandEncoder.beginComputePass");
	checkedBeginPass(PASS_COMPUTE);
	checkedPassQueries("GPUComputePassDescriptor.timestampWrites", descriptor.timestampWrites, 0);
	const pass = backend.beginComputePass(self, descriptor);
	markTimestampsWritten(descriptor.timestampWrites);
	return pass;
}

@inline export function setPipeline(this self: GPUComputePassEncoder, pipeline: GPUComputePipeline): void {
	useDevice("GPUComputePassEncoder.setPipeline");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "setPipeline");
	checkedComputePipeline(pipeline.id, pipelineRecords.slots[pipelineRecords.slotIndex(pipeline.id)].compute);
	markPipelineSet(pipeline.id);
	backend.setComputePipeline(pipeline);
}

@inline export function setBindGroup(this self: GPUComputePassEncoder, index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	useDevice("GPUComputePassEncoder.setBindGroup");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "setBindGroup");
	checkedBindGroupIndex(index);
	if (bindGroupRedundant(index, bindGroup.id, dynamicOffsets)) { return; }
	checkedBoundGroup(index, bindGroup, dynamicOffsets);
	markBindGroupSet(index, bindGroup.id, dynamicOffsets);
	backend.setComputeBindGroup(index, bindGroup, dynamicOffsets);
}

@inline export function dispatchWorkgroups(this self: GPUComputePassEncoder, x: int32, y: int32, z: int32): void {
	useDevice("GPUComputePassEncoder.dispatchWorkgroups");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "dispatchWorkgroups");
	checkedPipelineSet("dispatchWorkgroups");
	checkedDispatchBound();
	checkedDispatch(x, y, z, cachedLimits().maxComputeWorkgroupsPerDimension);
	backend.dispatchWorkgroups(x, y, z);
}

@inline export function dispatchWorkgroupsIndirect(this self: GPUComputePassEncoder, buffer: GPUBuffer, offset: int64): void {
	useDevice("GPUComputePassEncoder.dispatchWorkgroupsIndirect");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "dispatchWorkgroupsIndirect");
	checkedPipelineSet("dispatchWorkgroupsIndirect");
	checkedDispatchBound();
	const b = bufferRecords.slotIndex(buffer.id);
	checkedDispatchIndirect(buffer.id, bufferRecords.slots[b].usage, bufferRecords.slots[b].size, offset);
	markBufferRead(buffer.id);
	backend.dispatchWorkgroupsIndirect(buffer, offset);
}

@inline export function end(this self: GPUComputePassEncoder): void {
	onDeviceThread("GPUComputePassEncoder.end");
	defer backend.endUse();
	checkedEndPass(PASS_COMPUTE);
	backend.endComputePass();
}

@inline export function copyBufferToBuffer(
	this self: GPUCommandEncoder,
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyBufferToBuffer");
	checkedBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
	if (size == 0) { return; }
	markBufferRead(source.id);
	markBufferUsed(destination.id);
	backend.copyBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
}

@inline export function copyBufferToTexture(
	this self: GPUCommandEncoder,
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	copySize: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyBufferToTexture");
	checkedCopyBuffer("copyBufferToTexture", source.buffer, true);
	checkedCopyTexture("copyBufferToTexture", destination, false, copySize);
	markBufferRead(source.buffer.id);
	backend.copyBufferToTexture(source, destination, copySize);
}

@inline export function copyTextureToBuffer(
	this self: GPUCommandEncoder,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	copySize: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyTextureToBuffer");
	checkedCopyTexture("copyTextureToBuffer", source, true, copySize);
	checkedCopyBuffer("copyTextureToBuffer", destination.buffer, false);
	markTextureRead(source.texture.id);
	markBufferUsed(destination.buffer.id);
	backend.copyTextureToBuffer(source, destination, copySize);
}

@inline export function copyTextureToTexture(
	this self: GPUCommandEncoder,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	copySize: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyTextureToTexture");
	checkedTextureToTexture(source, destination, copySize);
	markTextureRead(source.texture.id);
	backend.copyTextureToTexture(source, destination, copySize);
}

// Writes uint64 nanoseconds (timestamp) or samples passed (occlusion) per query; GL blocks until the GPU has them, Metal, D3D12 and Vulkan record it.
@inline export function resolveQuerySet(
	this self: GPUCommandEncoder,
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("resolveQuerySet");
	checkedResolveQueries(querySet.id, firstQuery, queryCount, destination.id, destinationOffset);
	if (queryCount == 0) { return; }
	markBufferUsed(destination.id);
	backend.resolveQuerySet(querySet, firstQuery, queryCount, destination, destinationOffset);
	when (!voidDummy && !js && (voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))) {
		if (querySetRecords.record(querySet.id).timestamp && backend.timestampPeriod() != 1.0) {
			convertTimestamps(self, queryCount, destination, destinationOffset);
		}
	}
}

// The resolved queries bind as storage on a QUERY_RESOLVE buffer, Dawn's kInternalStorageBuffer
// (Buffer.cpp @da6952f30), so this group skips createBindGroup's STORAGE check.
function convertTimestamps(encoder: GPUCommandEncoder, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	when (!voidDummy && !js && (voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))) {
		if (timestampPipeline == 0) {
			const module = requested.createShaderModule(timestampsToNanosecondsShaderModule());
			timestampPipeline = requested.createComputePipeline({ label: "timestampsToNanoseconds", compute: { module } }).id;
			timestampModule = module.id;
			const scale = timestampScaleOf(backend.timestampPeriod());
			const values: Vec<uint32> = [scale.multiplier, scale.rightShift];
			timestampScale = requested.createBuffer({ label: "timestampScale", size: 8, usage: (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_DST as int32) }).id;
			requested.queue.writeBuffer({ id: timestampScale }, 0, values);
		}
		const pipeline: GPUComputePipeline = { id: timestampPipeline };
		let descriptor = { label: "timestampsToNanoseconds", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) } as GPUBindGroupDescriptor;
		descriptor.entries[0] = { binding: 0, buffer: destination, offset: destinationOffset, size: (queryCount as int64) * 8 };
		descriptor.entries[1] = { binding: 1, buffer: { id: timestampScale }, size: 8 };
		const group = storedBindGroup(descriptor);
		const pass = encoder.beginComputePass({});
		pass.setPipeline(pipeline);
		pass.setBindGroup(GPU_RESOURCE_GROUP, group, []);
		pass.dispatchWorkgroups((queryCount + 7) / 8, 1, 1);
		pass.end();
		group.destroy();
	}
}

@inline export function pushDebugGroup(this self: GPUCommandEncoder, label: string): void {
	useDevice("GPUCommandEncoder.pushDebugGroup");
	defer backend.endUse();
	checkedPushGroup();
	backend.pushDebugGroup(label);
}
@inline export function popDebugGroup(this self: GPUCommandEncoder): void {
	useDevice("GPUCommandEncoder.popDebugGroup");
	defer backend.endUse();
	checkedPopGroup();
	backend.popDebugGroup();
}
@inline export function insertDebugMarker(this self: GPUCommandEncoder, label: string): void {
	useDevice("GPUCommandEncoder.insertDebugMarker");
	defer backend.endUse();
	checkedMarker();
	backend.insertDebugMarker(label);
}
@inline export function pushDebugGroup(this self: GPURenderPassEncoder, label: string): void {
	useDevice("GPURenderPassEncoder.pushDebugGroup");
	defer backend.endUse();
	checkedPushGroup();
	backend.pushDebugGroup(label);
}
@inline export function popDebugGroup(this self: GPURenderPassEncoder): void {
	useDevice("GPURenderPassEncoder.popDebugGroup");
	defer backend.endUse();
	checkedPopGroup();
	backend.popDebugGroup();
}
@inline export function insertDebugMarker(this self: GPURenderPassEncoder, label: string): void {
	useDevice("GPURenderPassEncoder.insertDebugMarker");
	defer backend.endUse();
	checkedMarker();
	backend.insertDebugMarker(label);
}
@inline export function pushDebugGroup(this self: GPUComputePassEncoder, label: string): void {
	useDevice("GPUComputePassEncoder.pushDebugGroup");
	defer backend.endUse();
	checkedPushGroup();
	backend.pushDebugGroup(label);
}
@inline export function popDebugGroup(this self: GPUComputePassEncoder): void {
	useDevice("GPUComputePassEncoder.popDebugGroup");
	defer backend.endUse();
	checkedPopGroup();
	backend.popDebugGroup();
}
@inline export function insertDebugMarker(this self: GPUComputePassEncoder, label: string): void {
	useDevice("GPUComputePassEncoder.insertDebugMarker");
	defer backend.endUse();
	checkedMarker();
	backend.insertDebugMarker(label);
}

@inline export function beginOcclusionQuery(this self: GPURenderPassEncoder, queryIndex: int32): void {
	useDevice("GPURenderPassEncoder.beginOcclusionQuery");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "beginOcclusionQuery");
	checkedBeginOcclusion(queryIndex);
	checkedOcclusionQuery(queryIndex);
	backend.beginOcclusionQuery(queryIndex);
	markOcclusionBegun(queryIndex);
}
@inline export function endOcclusionQuery(this self: GPURenderPassEncoder): void {
	useDevice("GPURenderPassEncoder.endOcclusionQuery");
	defer backend.endUse();
	checkedEndOcclusion();
	backend.endOcclusionQuery();
	markOcclusionEnded();
}

// mapAsync blocks on native: the buffer is readable or writable on return. `size` 0 maps to the end.
@inline export function mapAsync(this self: GPUBuffer, mode: int32, offset: int64, size: int64): void {
	useDevice("GPUBuffer.mapAsync");
	defer backend.endUse();
	const index = bufferRecords.slotIndex(self.id);
	const record = bufferRecords.slots[index];
	const length = checkedMapAsync(self.id, record.usage, record.mapMode, record.size, mode, offset, size);
	backend.mapAsync(self, mode, offset, length);
	bufferRecords.slots[index].mapMode = mode;
	bufferRecords.slots[index].mapOffset = offset;
	bufferRecords.slots[index].mapSize = length;
}

function mappedLength(member: string, buffer: GPUBuffer, mode: GPUMapMode, offset: int64, size: int64): int64 {
	const b = bufferRecords.slotIndex(buffer.id);
	return checkedMappedRange(member, buffer.id, bufferRecords.slots[b].size, bufferRecords.slots[b].mapMode, bufferRecords.slots[b].mapOffset, bufferRecords.slots[b].mapSize, mode as int32, offset, size);
}

// A copy of the mapped bytes, not WebGPU's live ArrayBuffer view; a MAP_WRITE buffer takes writeMappedRange instead.
@inline export function getMappedRange(this self: GPUBuffer, offset: int64, size: int64): Vec<uint8> {
	useDevice("GPUBuffer.getMappedRange");
	defer backend.endUse();
	return backend.getMappedRange(self, offset, mappedLength("getMappedRange", self, GPUMapMode.READ, offset, size));
}

@inline export function writeMappedRange<T>(this self: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	useDevice("GPUBuffer.writeMappedRange");
	defer backend.endUse();
	if (data.length == 0) { return; }
	mappedLength("writeMappedRange", self, GPUMapMode.WRITE, offset, (data.length as int64) * (sizeof T as int64));
	backend.writeMappedRange(self, offset, data);
}

@inline export function unmap(this self: GPUBuffer): void {
	useDevice("GPUBuffer.unmap");
	defer backend.endUse();
	const index = bufferRecords.slotIndex(self.id);
	checkedUnmap(self.id, bufferRecords.slots[index].mapMode);
	bufferRecords.slots[index].mapMode = 0;
}

@inline export function finish(this self: GPUCommandEncoder): GPUCommandBuffer {
	useDevice("GPUCommandEncoder.finish");
	defer backend.endUse();
	checkedFinish();
	return backend.finish(self);
}

@inline export function setPipeline(this self: GPURenderPassEncoder, pipeline: GPURenderPipeline): void {
	useDevice("GPURenderPassEncoder.setPipeline");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setPipeline");
	checkedRenderPassPipeline(pipeline.id, pipelineRecords.slots[pipelineRecords.slotIndex(pipeline.id)].compute);
	markPipelineSet(pipeline.id);
	backend.setPipeline(pipeline);
}

@inline export function setVertexBuffer(this self: GPURenderPassEncoder, slot: int32, buffer: GPUBuffer, offset: int64): void {
	useDevice("GPURenderPassEncoder.setVertexBuffer");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setVertexBuffer");
	markVertexSet(slot, buffer.id, offset);
	backend.setVertexBuffer(slot, buffer, offset);
}

@inline export function setIndexBuffer(this self: GPURenderPassEncoder, buffer: GPUBuffer, indexFormat: GPUIndexFormat, offset: int64): void {
	useDevice("GPURenderPassEncoder.setIndexBuffer");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setIndexBuffer");
	markIndexSet(buffer.id, indexFormat, offset);
	backend.setIndexBuffer(buffer, indexFormat, offset);
}

@inline export function setBindGroup(this self: GPURenderPassEncoder, index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	useDevice("GPURenderPassEncoder.setBindGroup");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setBindGroup");
	checkedBindGroupIndex(index);
	if (bindGroupRedundant(index, bindGroup.id, dynamicOffsets)) { return; }
	checkedBoundGroup(index, bindGroup, dynamicOffsets);
	markBindGroupSet(index, bindGroup.id, dynamicOffsets);
	backend.setBindGroup(index, bindGroup, dynamicOffsets);
}

@inline export function setScissorRect(this self: GPURenderPassEncoder, x: int32, y: int32, width: int32, height: int32): void {
	useDevice("GPURenderPassEncoder.setScissorRect");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setScissorRect");
	checkedScissor(x, y, width, height);
	backend.setScissorRect(x, y, width, height);
}

@inline export function setViewport(
	this self: GPURenderPassEncoder,
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	checkedInPass(PASS_RENDER, "setViewport");
	checkedViewport(width, height, minDepth, maxDepth);
	backend.setViewport(x, y, width, height, minDepth, maxDepth);
}

@inline export function setBlendConstant(this self: GPURenderPassEncoder, color: GPUColor): void {
	useDevice("GPURenderPassEncoder.setBlendConstant");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setBlendConstant");
	backend.setBlendConstant(color);
}

@inline export function setStencilReference(this self: GPURenderPassEncoder, reference: uint32): void {
	useDevice("GPURenderPassEncoder.setStencilReference");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setStencilReference");
	backend.setStencilReference(reference);
}

@inline export function draw(this self: GPURenderPassEncoder, vertexCount: int32, instanceCount: int32, firstVertex: int32, firstInstance: int32): void {
	useDevice("GPURenderPassEncoder.draw");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "draw");
	checkedDrawState("draw", false);
	checkedDrawRange("draw", false, vertexCount, instanceCount, firstVertex, firstInstance);
	if (instanceCount != 0) { checkedDrawOffsets("draw", "firstVertex", firstVertex, firstInstance); }
	backend.draw(vertexCount, instanceCount, firstVertex, firstInstance);
}

@inline export function drawIndexed(
	this self: GPURenderPassEncoder,
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	checkedInPass(PASS_RENDER, "drawIndexed");
	checkedDrawState("drawIndexed", true);
	checkedDrawRange("drawIndexed", true, indexCount, instanceCount, firstIndex, firstInstance);
	if (instanceCount != 0) { checkedDrawOffsets("drawIndexed", "baseVertex", baseVertex, firstInstance); }
	backend.drawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
}

@inline export function drawIndexedIndirect(this self: GPURenderPassEncoder, indirectBuffer: GPUBuffer, indirectOffset: int64): void {
	useDevice("GPURenderPassEncoder.drawIndexedIndirect");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "drawIndexedIndirect");
	checkedDrawIndirect("drawIndexedIndirect", indirectBuffer.id, indirectOffset, 1);
	markBufferRead(indirectBuffer.id);
	backend.multiDrawIndexedIndirect(indirectBuffer, indirectOffset, 1);
}

// drawIndexedIndirect of a record whose firstIndex, baseVertex and firstInstance the caller keeps 0. Every
// backend counts vertex_index and instance_index alike from there, so a stage may read them.
@inline export function drawIndexedCounted(this self: GPURenderPassEncoder, indirectBuffer: GPUBuffer, indirectOffset: int64): void {
	useDevice("GPURenderPassEncoder.drawIndexedCounted");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "drawIndexedCounted");
	checkedDrawCounted("drawIndexedCounted", indirectBuffer.id, indirectOffset, 1);
	markBufferRead(indirectBuffer.id);
	backend.multiDrawIndexedIndirect(indirectBuffer, indirectOffset, 1);
}

@inline export function multiDrawIndexedIndirect(this self: GPURenderPassEncoder, indirectBuffer: GPUBuffer, indirectOffset: int64, maxDrawCount: int32): void {
	useDevice("GPURenderPassEncoder.multiDrawIndexedIndirect");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "multiDrawIndexedIndirect");
	checkedDrawIndirect("multiDrawIndexedIndirect", indirectBuffer.id, indirectOffset, maxDrawCount);
	markBufferRead(indirectBuffer.id);
	if (maxDrawCount == 0) { return; }
	backend.multiDrawIndexedIndirect(indirectBuffer, indirectOffset, maxDrawCount);
}

@inline export function end(this self: GPURenderPassEncoder): void {
	onDeviceThread("GPURenderPassEncoder.end");
	defer backend.endUse();
	checkedEndPass(PASS_RENDER);
	backend.endPass();
}

export function getCurrentTexture(swapchain: GPUNativeSwapchain): GPUTexture {
	useDevice("getCurrentTexture");
	defer backend.endUse();
	updateSwapchainTexture(swapchainColor, swapchain);
	if (swapchainDepth != 0) { updateSwapchainTexture(swapchainDepth, swapchain); }
	backend.acquireSwapchain(swapchain);
	return { id: swapchainColor };
}

function updateSwapchainTexture(id: uint32, swapchain: GPUNativeSwapchain): void {
	const t = textureRecords.slotIndex(id);
	textureRecords.slots[t].width = swapchain.width;
	textureRecords.slots[t].height = swapchain.height;
	textureRecords.slots[t].sampleCount = swapchain.sampleCount == 0 ? 1 : swapchain.sampleCount;
}

// The depth attachment the window adds to the canvas; valid after getCurrentTexture this frame.
export function getCurrentDepthTexture(): GPUTexture { onDeviceThread("getCurrentDepthTexture"); return { id: swapchainDepth }; }

export function getCanvasConfiguration(this self: GPUDevice): GPUCanvasConfiguration {
	useDevice("GPUDevice.getCanvasConfiguration");
	defer backend.endUse();
	return cachedCanvas();
}

export function isRenderable(this self: GPUDevice, format: GPUTextureFormat): boolean {
	useDevice("GPUDevice.isRenderable");
	defer backend.endUse();
	return !isCompressedFormat(format) && backend.formatRenderable(format);
}

export function frameIndex(this self: GPUDevice): uint32 { onDeviceThread("GPUDevice.frameIndex"); return (currentFrame() + 1) as uint32; }

export function liveCounts(this self: GPUDevice): GPULiveCounts {
	useDevice("GPUDevice.liveCounts");
	defer backend.endUse();
	let counts: GPULiveCounts = { buffers: bufferRecords.live() };
	for (const id of textureRecords.liveIds()) { if (textureRecords.slots[textureRecords.slotIndex(id)].swapchainView == 0) { counts.textures += 1; } }
	for (const id of viewRecords.liveIds()) { if (!viewRecords.slots[viewRecords.slotIndex(id)].swapchain) { counts.views += 1; } }
	counts.samplers = samplerRecords.live();
	counts.shaderModules = shaderRecords.live();
	counts.pipelines = pipelineRecords.live();
	if (timestampPipeline != 0) {
		counts.buffers -= 1;
		counts.shaderModules -= 1;
		counts.pipelines -= 1;
	}
	return counts;
}

@inline export function isAlive(this self: GPUBuffer): boolean { onDeviceThread("GPUBuffer.isAlive"); return bufferRecords.alive(self.id); }
@inline export function isAlive(this self: GPUTexture): boolean { onDeviceThread("GPUTexture.isAlive"); return textureRecords.alive(self.id); }
@inline export function readThisFrame(this self: GPUTexture): boolean { onDeviceThread("GPUTexture.readThisFrame"); return textureReadThisFrame(self.id); }
@inline export function isAlive(this self: GPUTextureView): boolean { onDeviceThread("GPUTextureView.isAlive"); return viewRecords.alive(self.id); }
@inline export function isAlive(this self: GPUSampler): boolean { onDeviceThread("GPUSampler.isAlive"); return samplerRecords.alive(self.id); }
