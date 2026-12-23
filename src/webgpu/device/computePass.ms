import * as backend from "./backend";
import {
	GPUBindGroup,
	GPUBuffer,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	checkedDispatchIndirect,
} from "../types.ms";
import {
	PASS_COMPUTE,
	bindGroupRedundant,
	cachedLimits,
	checkedBeginPass,
	checkedBindGroupIndex,
	checkedComputePipeline,
	checkedDispatch,
	checkedDispatchBound,
	checkedEndPass,
	checkedInPass,
	checkedMarker,
	checkedPassQueries,
	checkedPipelineSet,
	checkedPopGroup,
	checkedPushGroup,
	markBindGroupSet,
	markBufferRead,
	markPipelineSet,
	markTimestampsWritten,
} from "../validate.ms";
import { bufferRecords, pipelineRecords, slotIndex } from "../pool.ms";
import { checkedBoundGroup } from "./bindGroup";
import { onDeviceThread, useDevice } from "./deviceThread";

@inline export function beginComputePass(
	this self: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	useDevice("GPUCommandEncoder.beginComputePass");
	checkedBeginPass(PASS_COMPUTE);
	checkedPassQueries("GPUComputePassDescriptor.timestampWrites", descriptor.timestampWrites, 0);
	const pass = backend.beginComputePass(self, descriptor);
	markTimestampsWritten(descriptor.timestampWrites);
	return pass;
}

@inline export function setPipeline(
	this self: GPUComputePassEncoder,
	pipeline: GPUComputePipeline,
): void {
	useDevice("GPUComputePassEncoder.setPipeline");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "setPipeline");
	checkedComputePipeline(
		pipeline.id,
		pipelineRecords.slots[pipelineRecords.slotIndex(pipeline.id)].compute,
	);
	markPipelineSet(pipeline.id);
	backend.setComputePipeline(pipeline);
}

@inline export function setBindGroup(
	this self: GPUComputePassEncoder,
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	useDevice("GPUComputePassEncoder.setBindGroup");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "setBindGroup");
	checkedBindGroupIndex(index);
	if (bindGroupRedundant(index, bindGroup.id, dynamicOffsets)) { return; }
	checkedBoundGroup(index, bindGroup, dynamicOffsets);
	markBindGroupSet(index, bindGroup.id, dynamicOffsets);
	backend.setComputeBindGroup(index, bindGroup, dynamicOffsets);
}

@inline export function dispatchWorkgroups(
	this self: GPUComputePassEncoder,
	x: int32,
	y: int32,
	z: int32,
): void {
	useDevice("GPUComputePassEncoder.dispatchWorkgroups");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "dispatchWorkgroups");
	checkedPipelineSet("dispatchWorkgroups");
	checkedDispatchBound();
	checkedDispatch(x, y, z, cachedLimits().maxComputeWorkgroupsPerDimension);
	backend.dispatchWorkgroups(x, y, z);
}

@inline export function dispatchWorkgroupsIndirect(
	this self: GPUComputePassEncoder,
	buffer: GPUBuffer,
	offset: int64,
): void {
	useDevice("GPUComputePassEncoder.dispatchWorkgroupsIndirect");
	defer backend.endUse();
	checkedInPass(PASS_COMPUTE, "dispatchWorkgroupsIndirect");
	checkedPipelineSet("dispatchWorkgroupsIndirect");
	checkedDispatchBound();
	const b = bufferRecords.slotIndex(buffer.id);
	checkedDispatchIndirect(
		buffer.id,
		bufferRecords.slots[b].usage,
		bufferRecords.slots[b].size,
		offset,
	);
	markBufferRead(buffer.id);
	backend.dispatchWorkgroupsIndirect(buffer, offset);
}

@inline export function end(this self: GPUComputePassEncoder): void {
	onDeviceThread("GPUComputePassEncoder.end");
	defer backend.endUse();
	checkedEndPass(PASS_COMPUTE);
	backend.endComputePass();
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
