import {
	GPUBindGroup,
	GPUBindGroupEntry,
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
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import { boundFacts, entryOf, occlusionQueryIndex, occlusionSetId } from "../validate.ms";
import {
	bindGroupRecords,
	bufferRecords,
	querySetRecords,
	samplerRecords,
	shaderRecords,
	slotIndex,
	slotOf,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { bindGroups } from "./bindGroup";
import { indexSize, loadOp, storeOp } from "./conv";
import { pipelines } from "./pipeline";
import { querySets, writeTimestamp } from "./query";
import { shaders } from "./shader";

struct PassState {
	timestampSet: uint32;
	timestampEnd: int32;
}

struct ComputeState {
	timestampSet: uint32;
	timestampEnd: int32;
}

let pass: PassState = { timestampSet: 0 };
let computeBound: ComputeState = { timestampSet: 0 };

export function beginRenderPass(passEncoder: GPUCommandEncoder, descriptor: GPURenderPassDescriptor, extent: GPUExtent3D): GPURenderPassEncoder {
	const occlusionSet = descriptor.occlusionQuerySet.id;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.colorAttachments[i].view.id == 0) { continue; }
		loadOp(descriptor.colorAttachments[i].loadOp, `colorAttachments[${i}].loadOp`);
		storeOp(descriptor.colorAttachments[i].storeOp, `colorAttachments[${i}].storeOp`);
	}
	if (descriptor.depthStencilAttachment.view.id != 0) {
		loadOp(descriptor.depthStencilAttachment.depthLoadOp, "depthStencilAttachment.depthLoadOp");
		storeOp(descriptor.depthStencilAttachment.depthStoreOp, "depthStencilAttachment.depthStoreOp");
		const stencilLoadOp = descriptor.depthStencilAttachment.stencilLoadOp;
		if (stencilLoadOp != null) {
			loadOp(stencilLoadOp, "depthStencilAttachment.stencilLoadOp");
			storeOp(descriptor.depthStencilAttachment.stencilStoreOp, "depthStencilAttachment.stencilStoreOp");
		}
	}
	const writes = descriptor.timestampWrites;
	pass = { timestampSet: writes.querySet.id, timestampEnd: writes.endOfPassWriteIndex };
	if (writes.querySet.id != 0 && writes.beginningOfPassWriteIndex >= 0) {
		writeTimestamp(writes.querySet.id, writes.beginningOfPassWriteIndex);
	}
	return { id: 1 };
}

export function resetPasses(): void {
	pass = { timestampSet: 0 };
	computeBound = { timestampSet: 0 };
}

export function endPass(): void {
	if (pass.timestampSet != 0 && pass.timestampEnd >= 0) { writeTimestamp(pass.timestampSet, pass.timestampEnd); }
}

export function setPipeline(pipeline: GPURenderPipeline): void {}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	bufferRecords.slotIndex(buffer.id);
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	bufferRecords.slotIndex(buffer.id);
	indexSize(format);
}

export function setBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {}

export function setViewport(x: float32, y: float32, width: float32, height: float32, minDepth: float32, maxDepth: float32): void {
}

export function setBlendConstant(color: GPUColor): void {}

export function setStencilReference(reference: uint32): void {}

export function draw(vertexCount: int32, instanceCount: int32, firstVertex: int32, firstInstance: int32): void {
	if (instanceCount == 0) { return; }
	flush();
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
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	flush();
}

function flush(): void {
	const p = slotOf(boundFacts.pipeline);
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if (pipelines[p].strides[slot] == 0) { continue; }
		if (boundFacts.vertexBuffers[slot] == 0) { continue; }
		bufferRecords.slotIndex(boundFacts.vertexBuffers[slot]);
	}
	const s = shaderRecords.slotIndex(pipelines[p].shader);
	checkBoundGroups(s);
}

function checkBoundGroups(s: int32): void {
	if (shaders[s].uniformCount > 0) {
		const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]);
		for (let u = 0; u < shaders[s].uniformCount; u++) {
			bufferRecords.slotIndex(bindGroups[g].entries[entryOf(bindGroups[g], shaders[s].uniforms[u].binding)].buffer.id);
		}
	}
	if (shaders[s].resourceCount > 0) {
		const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]);
		for (let r = 0; r < shaders[s].resourceCount; r++) {
			const e = entryOf(bindGroups[g], shaders[s].resources[r].binding);
			const entry: GPUBindGroupEntry = bindGroups[g].entries[e];
			if (entry.buffer.id != 0) { bufferRecords.slotIndex(entry.buffer.id); }
			if (entry.textureView.id != 0) { textureRecords.slotIndex(viewRecords.slots[viewRecords.slotIndex(entry.textureView.id)].texture); }
			if (entry.sampler.id != 0) { samplerRecords.slotIndex(entry.sampler.id); }
		}
	}
}

export function beginComputePass(passEncoder: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	const writes = descriptor.timestampWrites;
	computeBound = {
		timestampSet: writes.querySet.id,
		timestampEnd: writes.endOfPassWriteIndex,
	};
	if (writes.querySet.id != 0 && writes.beginningOfPassWriteIndex >= 0) {
		writeTimestamp(writes.querySet.id, writes.beginningOfPassWriteIndex);
	}
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
}

export function setComputeBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
}

function checkCompute(): void {
	const p = slotOf(boundFacts.pipeline);
	const s = shaderRecords.slotIndex(pipelines[p].shader);
	checkBoundGroups(s);
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	checkCompute();
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	checkCompute();
}

export function endComputePass(): void {
	if (computeBound.timestampSet != 0 && computeBound.timestampEnd >= 0) {
		writeTimestamp(computeBound.timestampSet, computeBound.timestampEnd);
	}
	computeBound = { timestampSet: 0 };
}

export function pushDebugGroup(label: string): void {}

export function popDebugGroup(): void {}

export function insertDebugMarker(label: string): void {}

export function beginOcclusionQuery(queryIndex: int32): void {}

export function endOcclusionQuery(): void {
	const q = querySetRecords.slotIndex(occlusionSetId());
	querySets[q].values[occlusionQueryIndex()] = 0;
}
