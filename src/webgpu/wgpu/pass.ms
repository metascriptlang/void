import {
	GPUBindGroup,
	GPUBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPUExtent3D,
	GPUIndexFormat,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPU_DRAW_INDEXED_INDIRECT_STRIDE,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_COLOR_ATTACHMENTS,
	labelText,
} from "../types.ms";
import {
	bindGroupRecords,
	bufferRecords,
	pipelineRecords,
	querySetRecords,
	slotIndex,
	slotOf,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { NO_BIND_GROUP, bindGroups } from "./bindGroup";
import { buffers } from "./buffer";
import { WGPUTextureViewDimension } from "./constants";
import { indexFormat, loadOp, storeOp } from "./conv";
import { pipelines } from "./pipeline";
import { NO_QUERY_SET, querySets, timestampNative } from "./query";
import { stop } from "./stop";
import { textures, views } from "./texture";
import {
	WgRenderPass,
	wgBeginComputePass,
	wgBeginOcclusionQuery,
	wgBeginPass,
	wgDispatch,
	wgDispatchIndirect,
	wgDraw,
	wgDrawIndexed,
	wgDrawIndexedIndirect,
	wgEndComputePass,
	wgEndOcclusionQuery,
	wgEndPass,
	wgInsertDebugMarker,
	wgPopDebugGroup,
	wgPushDebugGroup,
	wgSetBindGroup,
	wgSetBlendConstant,
	wgSetComputeBindGroup,
	wgSetComputePipeline,
	wgSetIndexBuffer,
	wgSetPipeline,
	wgSetScissorRect,
	wgSetStencilReference,
	wgSetVertexBuffer,
	wgSetViewport,
} from "./wgpu.h";

@include("webgpu/webgpu.h");
extern const WGPUTextureViewDimension_3D: WGPUTextureViewDimension;

export function beginRenderPass(
	encoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	const occlusionId = descriptor.occlusionQuerySet.id;
	let pass: WgRenderPass = {};
	pass.width = extent.width;
	pass.height = extent.height;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		pass.colors[i].depthSlice = -1;
		if (attachment.view.id == 0) { continue; }
		const v = viewRecords.slotIndex(attachment.view.id);
		let resolve = views[v].swapchainResolve;
		if (attachment.resolveTarget.id != 0) {
			resolve = views[viewRecords.slotIndex(attachment.resolveTarget.id)].native;
		}
		const clear = attachment.clearValue;
		pass.colors[i] = {
			view: views[v].native,
			resolveTarget: resolve,
			loadOp: loadOp(attachment.loadOp, i, "loadOp") as int32,
			storeOp: storeOp(attachment.storeOp, i, "storeOp") as int32,
			depthSlice: views[v].dimension == WGPUTextureViewDimension_3D
				? attachment.depthSlice
				: -1,
			clear: [clear.r, clear.g, clear.b, clear.a],
		};
		pass.colorCount = i + 1;
	}
	const depthView = descriptor.depthStencilAttachment.view.id;
	if (depthView != 0) {
		const v = viewRecords.slotIndex(depthView);
		const info = textures[textureRecords.slotIndex(viewRecords.slots[v].texture)].info;
		const depth = descriptor.depthStencilAttachment;
		pass.depth.view = views[v].native;
		pass.depth.depthLoadOp = loadOp(depth.depthLoadOp, -1, "depthLoadOp") as int32;
		pass.depth.depthStoreOp = storeOp(depth.depthStoreOp, -1, "depthStoreOp") as int32;
		pass.depth.depthClear = depth.depthClearValue;
		if (info.stencil) {
			pass.depth.hasStencil = 1;
			pass.depth.stencilLoadOp = loadOp(depth.stencilLoadOp, -1, "stencilLoadOp") as int32;
			pass.depth.stencilStoreOp =
				storeOp(depth.stencilStoreOp, -1, "stencilStoreOp") as int32;
			pass.depth.stencilClear = depth.stencilClearValue as int32;
		}
	}
	const writes = descriptor.timestampWrites;
	pass.timestampBegin = writes.beginningOfPassWriteIndex;
	pass.timestampEnd = writes.endOfPassWriteIndex;
	if (wgBeginPass(
		pass,
		labelText(descriptor.label),
		occlusionId == 0 ? NO_QUERY_SET : querySets[querySetRecords.slotIndex(occlusionId)].native,
		timestampNative(writes),
	) == 0) {
		stop("wgpuCommandEncoderBeginRenderPass failed");
	}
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
	wgSetIndexBuffer(
		buffers[bufferRecords.slotIndex(buffer.id)].native,
		indexFormat(format) as int32,
		offset,
	);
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
	for (let i = 0; i < bindGroupRecords.slots[g].dynamicCount; i++) {
		offsets[i] = dynamicOffsets[i];
	}
	if (compute) {
		wgSetComputeBindGroup(
			index,
			bindGroups[g].native,
			bindGroupRecords.slots[g].dynamicCount,
			offsets[0],
		);
	} else {
		wgSetBindGroup(
			index,
			bindGroups[g].native,
			bindGroupRecords.slots[g].dynamicCount,
			offsets[0],
		);
	}
}

@inline export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	wgSetScissorRect(x, y, width, height);
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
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
	for (let i = 0; i < drawCount; i++) {
		wgDrawIndexedIndirect(native, offset + (i as int64) * GPU_DRAW_INDEXED_INDIRECT_STRIDE);
	}
}

export function beginComputePass(
	encoder: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	const writes = descriptor.timestampWrites;
	if (wgBeginComputePass(
		labelText(descriptor.label),
		timestampNative(writes),
		writes.beginningOfPassWriteIndex,
		writes.endOfPassWriteIndex,
	) == 0) {
		stop("wgpuCommandEncoderBeginComputePass failed");
	}
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	const p = pipelineRecords.slotIndex(pipeline.id);
	wgSetComputePipeline(pipelines[p].native);
}

export function setComputeBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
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

export function beginOcclusionQuery(queryIndex: int32): void {
	wgBeginOcclusionQuery(queryIndex);
}

export function endOcclusionQuery(): void {
	wgEndOcclusionQuery();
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
