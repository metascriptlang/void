import * as resources from "../resources";
import { closedBuffers } from "../queue";
import { GPUCommandBuffer, GPUCommandEncoder } from "../../types.ms";
import { natives, stopOnResource } from "./device";

export function createCommandEncoder(): GPUCommandEncoder { return { id: 1 }; }

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	const submitted = resources.callerSubmit(natives);
	if (!submitted.ok) { stopOnResource("submit", submitted.error); }
	resources.frameSubmitted(natives, submitted.value);
	const collected = resources.collect(natives);
	if (!collected.ok) { stopOnResource("submit", collected.error); }
}

export function submittedSerial(): uint64 { return natives.commandQueue.submitted; }

// The command buffers behind the one being recorded, not submitted yet.
export function closedCommandBuffers(): int32 { return closedBuffers(natives.commandQueue); }
