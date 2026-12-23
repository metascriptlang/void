import { dx12Dispatch, dx12Event, dx12ExecuteIndirect, dx12SetPipelineState } from "../d3d12.h";
import { slotOf } from "../../pool.ms";
import {
	GPUBuffer,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../../types.ms";
import { boundFacts } from "../../validate.ms";
import { STATE_INDIRECT_ARGUMENT, countDispatch, flushTransitions } from "../tracker.ms";
import { applyBindings } from "./bindGroup.ms";
import { usedBuffer } from "./buffer.ms";
import { GroupEvent } from "./debugGroup.ms";
import { commanded, descriptors, natives, ring } from "./device.ms";
import { dispatchSignature } from "./indirect.ms";
import { closePass, openPass } from "./passState.ms";
import { pipelines } from "./pipeline.ms";

export function beginComputePass(
	encoder: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	openPass(descriptor.label != null, descriptor.timestampWrites);
	descriptors.bound.signature = 0;
	const label = descriptor.label;
	if (label != null) { commanded(dx12Event(ring.list, GroupEvent.Begin as int32, label)); }
	return { id: 1 };
}

export function setComputePipeline(bound: GPUComputePipeline): void {
	commanded(dx12SetPipelineState(ring.list, pipelines[slotOf(bound.id)].state, 0));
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
	commanded(dx12ExecuteIndirect(
		ring.list,
		dispatchSignature,
		1,
		used.native,
		used.base + (offset as uint64),
	));
	countDispatch(natives.tracker);
}

export function endComputePass(): void {
	closePass();
}
