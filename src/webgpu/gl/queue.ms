import { GPUCommandBuffer, GPUCommandEncoder } from "../types.ms";
import { bound } from "./bound";
import { cacheClearBuffers, cacheClearUnits } from "./cache";
import { readDeferredGlError } from "./errors";

export function createCommandEncoder(): GPUCommandEncoder { return { id: 1 }; }

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	readDeferredGlError();
	cacheClearBuffers(false);
	cacheClearUnits(false);
	bound.vertexDirty = true;
	bound.indexDirty = true;
	bound.resourcesDirty = true;
}
