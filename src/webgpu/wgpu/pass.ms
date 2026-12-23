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
import {
	PASS_COLOR_COUNT,
	PASS_COLOR_OPS,
	PASS_COLOR_OP_STRIDE,
	PASS_DEPTH_CLEAR,
	PASS_DEPTH_LOAD,
	PASS_DEPTH_STENCIL,
	PASS_DEPTH_STORE,
	PASS_HEIGHT,
	PASS_SIZE,
	PASS_STENCIL_CLEAR,
	PASS_STENCIL_LOAD,
	PASS_STENCIL_STORE,
	PASS_TIMESTAMP_BEGIN,
	PASS_TIMESTAMP_END,
	PASS_WIDTH,
	WGPUTextureViewDimension,
} from "./constants";
import { indexFormat, loadOp, storeOp } from "./conv";
import { pipelines } from "./pipeline";
import { NO_QUERY_SET, querySets, timestampNative } from "./query";
import { stop } from "./stop";
import { NO_VIEW, textures, views } from "./texture";
import {
	WgViewImpl,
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

let pass: PassState = { timestampEnd: -1 };
let computeBound: ComputeState = { timestampEnd: -1 };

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
