import { GPUCommandBuffer, GPUCommandEncoder } from "../types.ms";
import { commitFrame } from "./frame";
import { dropIdleStaging } from "./staging";

export function createCommandEncoder(): GPUCommandEncoder { return { id: 1 }; }

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(submitted: GPUCommandBuffer): void {
	commitFrame();
	dropIdleStaging();
}
