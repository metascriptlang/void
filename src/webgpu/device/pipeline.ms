import * as backend from "./backend";
import {
	GPUBindGroupLayout,
	GPUComputePipeline,
	GPUComputePipelineDescriptor,
	GPUDevice,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	stop,
} from "../types.ms";
import {
	checkedRenderPipeline,
	isStripTopology,
	resolvedRenderPipeline,
	vertexBufferRecordOf,
	vertexSlotsOf,
} from "../validate.ms";
import {
	PipelineRecord,
	allocate,
	free,
	layoutRecords,
	pipelineRecords,
	record,
	shaderRecords,
	slotIndex,
	store,
} from "../pool.ms";
import { onDeviceThread, useDevice } from "./deviceThread";

@inline export function createRenderPipeline(
	this self: GPUDevice,
	descriptor: GPURenderPipelineDescriptor,
): GPURenderPipeline {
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
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		record.vertexBuffers[b] = vertexBufferRecordOf(descriptor.vertex.buffers[b]);
	}
	store(pipelineRecords, record);
	backend.createRenderPipeline(id, resolvedRenderPipeline(descriptor));
	return { id: id };
}

// Asks for what createRenderPipeline(descriptor) will need to be compiled off this thread, where
// the backend can: the ticket renderPipelineWaits takes, 0 where the backend compiles at
// createRenderPipeline.
@inline export function askRenderPipeline(
	this self: GPUDevice,
	descriptor: GPURenderPipelineDescriptor,
): int32 {
	useDevice("GPUDevice.askRenderPipeline");
	defer backend.endUse();
	checkedRenderPipeline(descriptor);
	return backend.askRenderPipeline(resolvedRenderPipeline(descriptor));
}

// Starts compiling every pipeline asked for so far, in that order.
@inline export function startAskedPipelines(this self: GPUDevice): void {
	useDevice("GPUDevice.startAskedPipelines");
	defer backend.endUse();
	backend.startAskedPipelines();
}

@inline export function renderPipelineWaits(this self: GPUDevice, ticket: int32): boolean {
	useDevice("GPUDevice.renderPipelineWaits");
	defer backend.endUse();
	return backend.renderPipelineWaits(ticket);
}

@inline export function createComputePipeline(
	this self: GPUDevice,
	descriptor: GPUComputePipelineDescriptor,
): GPUComputePipeline {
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

@inline export function getBindGroupLayout(
	this self: GPURenderPipeline,
	index: int32,
): GPUBindGroupLayout {
	onDeviceThread("GPURenderPipeline.getBindGroupLayout");
	return layoutOf(self.id, index);
}
@inline export function getBindGroupLayout(
	this self: GPUComputePipeline,
	index: int32,
): GPUBindGroupLayout {
	onDeviceThread("GPUComputePipeline.getBindGroupLayout");
	return layoutOf(self.id, index);
}

function layoutOf(pipeline: uint32, index: int32): GPUBindGroupLayout {
	const p = pipelineRecords.slotIndex(pipeline);
	if (index != GPU_UNIFORM_GROUP && index != GPU_RESOURCE_GROUP) {
		stop(`getBindGroupLayout index '${index}' is not supported`);
	}
	if (pipelineRecords.slots[p].layouts[index] == 0) {
		const id = allocate(layoutRecords);
		store(layoutRecords, { id: id, pipeline: pipeline, group: index });
		pipelineRecords.slots[p].layouts[index] = id;
	}
	return { id: pipelineRecords.slots[p].layouts[index] };
}

export function destroyPipeline(pipeline: uint32): void {
	const layouts = pipelineRecords.slots[pipelineRecords.slotIndex(pipeline)].layouts;
	backend.destroyRenderPipeline({ id: pipeline });
	for (let g = 0; g < 2; g++) { if (layouts[g] != 0) { free(layoutRecords, layouts[g]); } }
	free(pipelineRecords, pipeline);
}

@inline export function destroy(this self: GPUComputePipeline): void {
	useDevice("GPUComputePipeline.destroy");
	defer backend.endUse();
	destroyPipeline(self.id);
}
@inline export function destroy(this self: GPURenderPipeline): void {
	useDevice("GPURenderPipeline.destroy");
	defer backend.endUse();
	destroyPipeline(self.id);
}
