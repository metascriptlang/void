import * as pipelines from "../pipeline";
import * as resources from "../resources";
import { computeBuffer } from "../queue";
import { stopOnVulkan } from "../status";
import {
	GPUBuffer,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
} from "../../types.ms";
import { natives, programs, ran } from "./device";
import { beginTimestamps, endTimestamps } from "./query";

export function beginComputePass(
	encoder: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	resources.settle(natives);
	if (!computeBuffer(natives.commandQueue).ok) { stopOnVulkan(); }
	beginTimestamps(descriptor.timestampWrites);
	pipelines.beginBindings(programs, true);
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	pipelines.setPipeline(programs, pipeline.id);
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	ran("dispatchWorkgroups", pipelines.dispatchWorkgroups(programs, natives, x, y, z));
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	ran(
		"dispatchWorkgroupsIndirect",
		pipelines.dispatchWorkgroupsIndirect(programs, natives, buffer, offset),
	);
}

export function endComputePass(): void {
	endTimestamps();
	resources.settle(natives);
}
