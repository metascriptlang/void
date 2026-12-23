import { GPUCommandBuffer, GPUCommandEncoder } from "../types.ms";
import { stop } from "./stop";
import { wgBeginEncoder, wgFinish, wgSubmit } from "./wgpu.h";

export function createCommandEncoder(): GPUCommandEncoder {
	if (wgBeginEncoder() == 0) { stop("wgpuDeviceCreateCommandEncoder failed"); }
	return { id: 1 };
}

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	if (wgFinish() == 0) { stop("wgpuCommandEncoderFinish failed"); }
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	wgSubmit();
}
