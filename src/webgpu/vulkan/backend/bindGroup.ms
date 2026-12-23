import * as pipelines from "../pipeline";
import { GPUBindGroup, GPUBindGroupDescriptor } from "../../types.ms";
import { natives, programs, ran } from "./device";

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	ran("createBindGroup", pipelines.createBindGroup(programs, natives, id, descriptor));
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	pipelines.destroyBindGroup(programs, natives, bindGroup.id);
}

export function setBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	pipelines.setBindGroup(programs, index);
}

export function setComputeBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	pipelines.setBindGroup(programs, index);
}
