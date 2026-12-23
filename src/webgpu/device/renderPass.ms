import * as backend from "./backend";
import {
	GPUBindGroup,
	GPUBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUIndexFormat,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPU_MAX_COLOR_ATTACHMENTS,
} from "../types.ms";
import {
	AttachmentFacts,
	PASS_RENDER,
	RenderPassFacts,
	attachOcclusionSet,
	attachmentFactsOf,
	bindGroupRedundant,
	checkedBeginOcclusion,
	checkedBeginPass,
	checkedBindGroupIndex,
	checkedDrawCounted,
	checkedDrawIndirect,
	checkedDrawOffsets,
	checkedDrawRange,
	checkedDrawState,
	checkedEndOcclusion,
	checkedEndPass,
	checkedInPass,
	checkedMarker,
	checkedOcclusionQuery,
	checkedPassQueries,
	checkedPopGroup,
	checkedPushGroup,
	checkedRenderPass,
	checkedRenderPassPipeline,
	checkedScissor,
	checkedViewport,
	markBindGroupSet,
	markBufferRead,
	markIndexSet,
	markLoadedAttachments,
	markOcclusionBegun,
	markOcclusionEnded,
	markPipelineSet,
	markTimestampsWritten,
	markVertexSet,
} from "../validate.ms";
import { pipelineRecords, slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { checkedBoundGroup } from "./bindGroup";
import { onDeviceThread, useDevice } from "./deviceThread";

@inline export function beginRenderPass(
	this self: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
): GPURenderPassEncoder {
	useDevice("GPUCommandEncoder.beginRenderPass");
	checkedBeginPass(PASS_RENDER);
	attachOcclusionSet(descriptor.occlusionQuerySet.id);
	checkedPassQueries(
		"GPURenderPassDescriptor.timestampWrites",
		descriptor.timestampWrites,
		descriptor.occlusionQuerySet.id,
	);
	fillPassFacts(descriptor);
	const pass = backend.beginRenderPass(
		self,
		descriptor,
		checkedRenderPass(descriptor, passFacts),
	);
	markLoadedAttachments(descriptor);
	markTimestampsWritten(descriptor.timestampWrites);
	return pass;
}

let passFacts: RenderPassFacts = { depth: { texture: 0 } };

function fillPassFacts(descriptor: GPURenderPassDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		if (attachment.view.id != 0) { passFacts.colors[i] = attachmentFacts(attachment.view.id); }
		if (attachment.resolveTarget.id != 0) {
			passFacts.resolves[i] = attachmentFacts(attachment.resolveTarget.id);
		}
	}
	const depth = descriptor.depthStencilAttachment.view;
	if (depth.id != 0) { passFacts.depth = attachmentFacts(depth.id); }
}

function attachmentFacts(view: uint32): AttachmentFacts {
	const v = viewRecords.slotIndex(view);
	return attachmentFactsOf(
		viewRecords.slots[v],
		textureRecords.slots[textureRecords.slotIndex(viewRecords.slots[v].texture)],
	);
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

@inline export function beginOcclusionQuery(
	this self: GPURenderPassEncoder,
	queryIndex: int32,
): void {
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

@inline export function setPipeline(
	this self: GPURenderPassEncoder,
	pipeline: GPURenderPipeline,
): void {
	useDevice("GPURenderPassEncoder.setPipeline");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setPipeline");
	checkedRenderPassPipeline(
		pipeline.id,
		pipelineRecords.slots[pipelineRecords.slotIndex(pipeline.id)].compute,
	);
	markPipelineSet(pipeline.id);
	backend.setPipeline(pipeline);
}

@inline export function setVertexBuffer(
	this self: GPURenderPassEncoder,
	slot: int32,
	buffer: GPUBuffer,
	offset: int64,
): void {
	useDevice("GPURenderPassEncoder.setVertexBuffer");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setVertexBuffer");
	markVertexSet(slot, buffer.id, offset);
	backend.setVertexBuffer(slot, buffer, offset);
}

@inline export function setIndexBuffer(
	this self: GPURenderPassEncoder,
	buffer: GPUBuffer,
	indexFormat: GPUIndexFormat,
	offset: int64,
): void {
	useDevice("GPURenderPassEncoder.setIndexBuffer");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setIndexBuffer");
	markIndexSet(buffer.id, indexFormat, offset);
	backend.setIndexBuffer(buffer, indexFormat, offset);
}

@inline export function setBindGroup(
	this self: GPURenderPassEncoder,
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	useDevice("GPURenderPassEncoder.setBindGroup");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setBindGroup");
	checkedBindGroupIndex(index);
	if (bindGroupRedundant(index, bindGroup.id, dynamicOffsets)) { return; }
	checkedBoundGroup(index, bindGroup, dynamicOffsets);
	markBindGroupSet(index, bindGroup.id, dynamicOffsets);
	backend.setBindGroup(index, bindGroup, dynamicOffsets);
}

@inline export function setScissorRect(
	this self: GPURenderPassEncoder,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
): void {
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

@inline export function setStencilReference(
	this self: GPURenderPassEncoder,
	reference: uint32,
): void {
	useDevice("GPURenderPassEncoder.setStencilReference");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "setStencilReference");
	backend.setStencilReference(reference);
}

@inline export function draw(
	this self: GPURenderPassEncoder,
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	useDevice("GPURenderPassEncoder.draw");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "draw");
	checkedDrawState("draw", false);
	checkedDrawRange("draw", false, vertexCount, instanceCount, firstVertex, firstInstance);
	if (instanceCount != 0) {
		checkedDrawOffsets("draw", "firstVertex", firstVertex, firstInstance);
	}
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
	if (instanceCount != 0) {
		checkedDrawOffsets("drawIndexed", "baseVertex", baseVertex, firstInstance);
	}
	backend.drawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
}

@inline export function drawIndexedIndirect(
	this self: GPURenderPassEncoder,
	indirectBuffer: GPUBuffer,
	indirectOffset: int64,
): void {
	useDevice("GPURenderPassEncoder.drawIndexedIndirect");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "drawIndexedIndirect");
	checkedDrawIndirect("drawIndexedIndirect", indirectBuffer.id, indirectOffset, 1);
	markBufferRead(indirectBuffer.id);
	backend.multiDrawIndexedIndirect(indirectBuffer, indirectOffset, 1);
}

// drawIndexedIndirect of a record whose firstIndex, baseVertex and firstInstance the caller keeps
// 0. Every backend counts vertex_index and instance_index alike from there, so a stage may read
// them.
@inline export function drawIndexedCounted(
	this self: GPURenderPassEncoder,
	indirectBuffer: GPUBuffer,
	indirectOffset: int64,
): void {
	useDevice("GPURenderPassEncoder.drawIndexedCounted");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "drawIndexedCounted");
	checkedDrawCounted("drawIndexedCounted", indirectBuffer.id, indirectOffset, 1);
	markBufferRead(indirectBuffer.id);
	backend.multiDrawIndexedIndirect(indirectBuffer, indirectOffset, 1);
}

@inline export function multiDrawIndexedIndirect(
	this self: GPURenderPassEncoder,
	indirectBuffer: GPUBuffer,
	indirectOffset: int64,
	maxDrawCount: int32,
): void {
	useDevice("GPURenderPassEncoder.multiDrawIndexedIndirect");
	defer backend.endUse();
	checkedInPass(PASS_RENDER, "multiDrawIndexedIndirect");
	checkedDrawIndirect(
		"multiDrawIndexedIndirect",
		indirectBuffer.id,
		indirectOffset,
		maxDrawCount,
	);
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
