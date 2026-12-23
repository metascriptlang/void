import * as vulkan from "../vulkan/backend.ms";
import * as gl from "../gl/backend.ms";
import { runOnVulkan, runningVulkan } from "../running.ms";
import { TextureRecord, ViewRecord } from "../pool.ms";
import {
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
} from "../types.ms";

export type NativeEnvironment = gl.NativeEnvironment;
export type NativeSwapchain = gl.NativeSwapchain;

export let BACKEND: string = "gl";

@exportName("voidBackendChoose")
export function chooseBackend(onVulkan: int32): void {
	runOnVulkan(onVulkan != 0);
	BACKEND = onVulkan != 0 ? vulkan.BACKEND : gl.BACKEND;
}

export function setup(environment: NativeEnvironment): GPUDevice {
	if (!runningVulkan()) { return gl.setup(environment); }
	return vulkan.setup({
		device: environment.device,
		context: environment.context,
		colorFormat: environment.colorFormat,
		depthFormat: environment.depthFormat,
		sampleCount: environment.sampleCount,
	});
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (!runningVulkan()) {
		gl.acquireSwapchain(swapchain);
		return;
	}
	vulkan.acquireSwapchain({
		width: swapchain.width,
		height: swapchain.height,
		sampleCount: swapchain.sampleCount,
		renderView: swapchain.renderView,
		resolveView: swapchain.resolveView,
		depthStencilView: swapchain.depthStencilView,
	});
}

export function adapterInfo(): GPUAdapterInfo {
	return runningVulkan() ? vulkan.adapterInfo() : gl.adapterInfo();
}

export function adoptSwapchain(color: uint32, depth: uint32): void {
	if (runningVulkan()) {
		vulkan.adoptSwapchain(color, depth);
	} else {
		gl.adoptSwapchain(color, depth);
	}
}

export function beginComputePass(
	encoder: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	return runningVulkan()
		? vulkan.beginComputePass(encoder, descriptor)
		: gl.beginComputePass(encoder, descriptor);
}

export function beginOcclusionQuery(queryIndex: int32): void {
	if (runningVulkan()) {
		vulkan.beginOcclusionQuery(queryIndex);
	} else {
		gl.beginOcclusionQuery(queryIndex);
	}
}

export function beginRenderPass(
	encoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	return runningVulkan()
		? vulkan.beginRenderPass(encoder, descriptor, extent)
		: gl.beginRenderPass(encoder, descriptor, extent);
}

export function beginUse(): void {
	if (runningVulkan()) { vulkan.beginUse(); } else { gl.beginUse(); }
}

export function copyBufferToBuffer(
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	if (runningVulkan()) {
		vulkan.copyBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
	} else {
		gl.copyBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
	}
}

export function copyBufferToTexture(
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	if (runningVulkan()) {
		vulkan.copyBufferToTexture(source, destination, size);
	} else {
		gl.copyBufferToTexture(source, destination, size);
	}
}

export function copyTextureToBuffer(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): void {
	if (runningVulkan()) {
		vulkan.copyTextureToBuffer(source, destination, size);
	} else {
		gl.copyTextureToBuffer(source, destination, size);
	}
}

export function copyTextureToTexture(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	if (runningVulkan()) {
		vulkan.copyTextureToTexture(source, destination, size);
	} else {
		gl.copyTextureToTexture(source, destination, size);
	}
}

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	if (runningVulkan()) {
		vulkan.createBindGroup(id, descriptor);
	} else {
		gl.createBindGroup(id, descriptor);
	}
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	if (runningVulkan()) {
		vulkan.createBuffer(id, descriptor);
	} else {
		gl.createBuffer(id, descriptor);
	}
}

export function createCommandEncoder(): GPUCommandEncoder {
	return runningVulkan() ? vulkan.createCommandEncoder() : gl.createCommandEncoder();
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	if (runningVulkan()) {
		vulkan.createComputePipeline(id, descriptor);
	} else {
		gl.createComputePipeline(id, descriptor);
	}
}

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	if (runningVulkan()) {
		vulkan.createQuerySet(id, descriptor);
	} else {
		gl.createQuerySet(id, descriptor);
	}
}

export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	return runningVulkan()
		? vulkan.askRenderPipeline(descriptor)
		: gl.askRenderPipeline(descriptor);
}

export function startAskedPipelines(): void {
	if (runningVulkan()) { vulkan.startAskedPipelines(); } else { gl.startAskedPipelines(); }
}

export function renderPipelineWaits(ticket: int32): boolean {
	return runningVulkan() ? vulkan.renderPipelineWaits(ticket) : gl.renderPipelineWaits(ticket);
}

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	if (runningVulkan()) {
		vulkan.createRenderPipeline(id, descriptor);
	} else {
		gl.createRenderPipeline(id, descriptor);
	}
}

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	if (runningVulkan()) {
		vulkan.createSampler(id, descriptor);
	} else {
		gl.createSampler(id, descriptor);
	}
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	if (runningVulkan()) {
		vulkan.createShaderModule(id, descriptor);
	} else {
		gl.createShaderModule(id, descriptor);
	}
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	if (runningVulkan()) {
		vulkan.createTexture(texture, descriptor);
	} else {
		gl.createTexture(texture, descriptor);
	}
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	if (runningVulkan()) {
		vulkan.createView(view, descriptor);
	} else {
		gl.createView(view, descriptor);
	}
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	if (runningVulkan()) {
		vulkan.destroyBindGroup(bindGroup);
	} else {
		gl.destroyBindGroup(bindGroup);
	}
}

export function destroyBuffer(buffer: GPUBuffer): void {
	if (runningVulkan()) { vulkan.destroyBuffer(buffer); } else { gl.destroyBuffer(buffer); }
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	if (runningVulkan()) {
		vulkan.destroyQuerySet(querySet);
	} else {
		gl.destroyQuerySet(querySet);
	}
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	if (runningVulkan()) {
		vulkan.destroyRenderPipeline(pipeline);
	} else {
		gl.destroyRenderPipeline(pipeline);
	}
}

export function destroySampler(sampler: GPUSampler): void {
	if (runningVulkan()) { vulkan.destroySampler(sampler); } else { gl.destroySampler(sampler); }
}

export function destroyShaderModule(module: GPUShaderModule): void {
	if (runningVulkan()) {
		vulkan.destroyShaderModule(module);
	} else {
		gl.destroyShaderModule(module);
	}
}

export function destroyTexture(texture: GPUTexture): void {
	if (runningVulkan()) { vulkan.destroyTexture(texture); } else { gl.destroyTexture(texture); }
}

export function destroyView(view: GPUTextureView): void {
	if (runningVulkan()) { vulkan.destroyView(view); } else { gl.destroyView(view); }
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	if (runningVulkan()) {
		vulkan.dispatchWorkgroups(x, y, z);
	} else {
		gl.dispatchWorkgroups(x, y, z);
	}
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	if (runningVulkan()) {
		vulkan.dispatchWorkgroupsIndirect(buffer, offset);
	} else {
		gl.dispatchWorkgroupsIndirect(buffer, offset);
	}
}

export function draw(
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	if (runningVulkan()) {
		vulkan.draw(vertexCount, instanceCount, firstVertex, firstInstance);
	} else {
		gl.draw(vertexCount, instanceCount, firstVertex, firstInstance);
	}
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (runningVulkan()) {
		vulkan.drawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
	} else {
		gl.drawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
	}
}

export function endComputePass(): void {
	if (runningVulkan()) { vulkan.endComputePass(); } else { gl.endComputePass(); }
}

export function endOcclusionQuery(): void {
	if (runningVulkan()) { vulkan.endOcclusionQuery(); } else { gl.endOcclusionQuery(); }
}

export function endPass(): void {
	if (runningVulkan()) { vulkan.endPass(); } else { gl.endPass(); }
}

export function endUse(): void {
	if (runningVulkan()) { vulkan.endUse(); } else { gl.endUse(); }
}

export function features(): GPUSupportedFeatures {
	return runningVulkan() ? vulkan.features() : gl.features();
}

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return runningVulkan() ? vulkan.finish(encoder) : gl.finish(encoder);
}

export function formatRenderable(format: GPUTextureFormat): boolean {
	return runningVulkan() ? vulkan.formatRenderable(format) : gl.formatRenderable(format);
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	return runningVulkan()
		? vulkan.getMappedRange(buffer, offset, length)
		: gl.getMappedRange(buffer, offset, length);
}

export function insertDebugMarker(label: string): void {
	if (runningVulkan()) { vulkan.insertDebugMarker(label); } else { gl.insertDebugMarker(label); }
}

export function limits(): GPUSupportedLimits {
	return runningVulkan() ? vulkan.limits() : gl.limits();
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	if (runningVulkan()) {
		vulkan.mapAsync(buffer, mode, offset, length);
	} else {
		gl.mapAsync(buffer, mode, offset, length);
	}
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	if (runningVulkan()) {
		vulkan.multiDrawIndexedIndirect(buffer, offset, drawCount);
	} else {
		gl.multiDrawIndexedIndirect(buffer, offset, drawCount);
	}
}

export function popDebugGroup(): void {
	if (runningVulkan()) { vulkan.popDebugGroup(); } else { gl.popDebugGroup(); }
}

export function pushDebugGroup(label: string): void {
	if (runningVulkan()) { vulkan.pushDebugGroup(label); } else { gl.pushDebugGroup(label); }
}

export function resolveQuerySet(
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	if (runningVulkan()) {
		vulkan.resolveQuerySet(querySet, firstQuery, queryCount, destination, destinationOffset);
	} else {
		gl.resolveQuerySet(querySet, firstQuery, queryCount, destination, destinationOffset);
	}
}

export function timestampPeriod(): float32 {
	return runningVulkan() ? vulkan.timestampPeriod() : 1.0;
}

export function setBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	if (runningVulkan()) {
		vulkan.setBindGroup(index, bindGroup, dynamicOffsets);
	} else {
		gl.setBindGroup(index, bindGroup, dynamicOffsets);
	}
}

export function setBlendConstant(color: GPUColor): void {
	if (runningVulkan()) { vulkan.setBlendConstant(color); } else { gl.setBlendConstant(color); }
}

export function setComputeBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	if (runningVulkan()) {
		vulkan.setComputeBindGroup(index, bindGroup, dynamicOffsets);
	} else {
		gl.setComputeBindGroup(index, bindGroup, dynamicOffsets);
	}
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	if (runningVulkan()) {
		vulkan.setComputePipeline(pipeline);
	} else {
		gl.setComputePipeline(pipeline);
	}
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	if (runningVulkan()) {
		vulkan.setIndexBuffer(buffer, format, offset);
	} else {
		gl.setIndexBuffer(buffer, format, offset);
	}
}

export function setPipeline(pipeline: GPURenderPipeline): void {
	if (runningVulkan()) { vulkan.setPipeline(pipeline); } else { gl.setPipeline(pipeline); }
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	if (runningVulkan()) {
		vulkan.setScissorRect(x, y, width, height);
	} else {
		gl.setScissorRect(x, y, width, height);
	}
}

export function setStencilReference(reference: uint32): void {
	if (runningVulkan()) {
		vulkan.setStencilReference(reference);
	} else {
		gl.setStencilReference(reference);
	}
}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	if (runningVulkan()) {
		vulkan.setVertexBuffer(slot, buffer, offset);
	} else {
		gl.setVertexBuffer(slot, buffer, offset);
	}
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	if (runningVulkan()) {
		vulkan.setViewport(x, y, width, height, minDepth, maxDepth);
	} else {
		gl.setViewport(x, y, width, height, minDepth, maxDepth);
	}
}

export function shutdown(): void {
	if (runningVulkan()) { vulkan.shutdown(); } else { gl.shutdown(); }
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	if (runningVulkan()) { vulkan.submit(commandBuffer); } else { gl.submit(commandBuffer); }
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	if (runningVulkan()) {
		vulkan.writeBuffer(buffer, offset, data);
	} else {
		gl.writeBuffer(buffer, offset, data);
	}
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	if (runningVulkan()) {
		vulkan.writeMappedRange(buffer, offset, data);
	} else {
		gl.writeMappedRange(buffer, offset, data);
	}
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	if (runningVulkan()) {
		vulkan.writeTexture(destination, data, layout, size);
	} else {
		gl.writeTexture(destination, data, layout, size);
	}
}
