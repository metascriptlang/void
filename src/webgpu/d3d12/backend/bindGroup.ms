import { bindGroupRecords, slotOf } from "../../pool.ms";
import { GPUBindGroup, GPUBindGroupDescriptor } from "../../types.ms";
import * as descriptor from "../descriptor.ms";
import { stop } from "../frame.ms";
import { descriptors, natives, opened, ran, ring } from "./device.ms";
import { layouts } from "./pipeline.ms";

export function createBindGroup(id: uint32, groupDescriptor: GPUBindGroupDescriptor): void {
	opened("createBindGroup");
	const pipeline = bindGroupRecords.record(id).pipeline;
	const layout = layouts[slotOf(pipeline)];
	if (layout.signature == 0) {
		stop(`createBindGroup: pipeline ${pipeline} has no d3d12 root signature`);
	}
	ran(
		"createBindGroup",
		descriptor.createGroup(descriptors, natives, id, layout.shader, groupDescriptor),
	);
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	descriptor.destroyGroup(descriptors, ring, bindGroup.id);
}

export function setBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	descriptor.setGroup(descriptors, index, bindGroup.id, dynamicOffsets);
}

export function setComputeBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	descriptor.setGroup(descriptors, index, bindGroup.id, dynamicOffsets);
}

@inline export function applyBindings(pipeline: uint32): void {
	ran(
		"applyBindings",
		descriptor.applyBindings(descriptors, natives, ring, layouts[slotOf(pipeline)]),
	);
}
