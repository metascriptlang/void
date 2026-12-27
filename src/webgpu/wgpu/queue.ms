import { GPUCommandBuffer, GPUCommandEncoder } from "../types.ms";
import { stop } from "./stop";
import {
	WgBufferImpl, WgQuerySetImpl, WgTextureImpl, wgBeginEncoder, wgDestroyBuffer, wgDestroyQuerySet,
	wgDestroyTexture, wgFinish, wgSubmit,
} from "./wgpu.h";

let recording: boolean = false;
let waitingBuffers: Vec<Ptr<WgBufferImpl>> = [];
let waitingTextures: Vec<Ptr<WgTextureImpl>> = [];
let waitingQuerySets: Vec<Ptr<WgQuerySetImpl>> = [];

// WebGPU refuses a submit whose commands name a destroyed object, so one destroyed while commands are
// recorded waits for their submit, as Babylon.js keeps its _deferredReleaseBuffers
// (webgpuBufferManager.ts:212 @dafb8b0).
export function destroyBufferAfterSubmit(buffer: Ptr<WgBufferImpl>): void {
	if (recording) { waitingBuffers.push(buffer); } else { wgDestroyBuffer(buffer); }
}

export function destroyTextureAfterSubmit(texture: Ptr<WgTextureImpl>): void {
	if (recording) { waitingTextures.push(texture); } else { wgDestroyTexture(texture); }
}

export function destroyQuerySetAfterSubmit(querySet: Ptr<WgQuerySetImpl>): void {
	if (recording) { waitingQuerySets.push(querySet); } else { wgDestroyQuerySet(querySet); }
}

// The recorded commands were submitted, or dropped with their device.
export function commandsLeft(): void {
	recording = false;
	for (const buffer of waitingBuffers) { wgDestroyBuffer(buffer); }
	for (const texture of waitingTextures) { wgDestroyTexture(texture); }
	for (const querySet of waitingQuerySets) { wgDestroyQuerySet(querySet); }
	waitingBuffers.length = 0;
	waitingTextures.length = 0;
	waitingQuerySets.length = 0;
}

export function createCommandEncoder(): GPUCommandEncoder {
	if (wgBeginEncoder() == 0) { stop("wgpuDeviceCreateCommandEncoder failed"); }
	recording = true;
	return { id: 1 };
}

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	if (wgFinish() == 0) { stop("wgpuCommandEncoderFinish failed"); }
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	wgSubmit();
	commandsLeft();
}
