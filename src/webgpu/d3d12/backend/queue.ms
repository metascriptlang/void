import { slotOf } from "../../pool.ms";
import { GPUCommandBuffer, GPUCommandEncoder } from "../../types.ms";
import * as descriptor from "../descriptor.ms";
import { NativeError, submit as submitFrame } from "../frame.ms";
import * as resources from "../resources.ms";
import { STATE_PRESENT, transition } from "../tracker.ms";
import { swapchainColor } from "./canvas.ms";
import { descriptors, natives, noteRemoved, opened, ring, stopOnFrame } from "./device.ms";

export let encoding = false;

export function createCommandEncoder(): GPUCommandEncoder {
	opened("createCommandEncoder");
	encoding = true;
	return { id: 1 };
}

export function finish(encoder: GPUCommandEncoder): GPUCommandBuffer {
	return { id: 1 };
}

export function submit(commandBuffer: GPUCommandBuffer): void {
	opened("submit");
	submitted("submit");
	ring.frames += 1;
}

export function submitted(call: string): void {
	if (
		swapchainColor != 0 &&
		natives.textures[slotOf(swapchainColor)].tracked != resources.NO_TRACKING
	) {
		transition(
			natives.tracker,
			natives.textures[slotOf(swapchainColor)].tracked,
			STATE_PRESENT,
		);
	}
	const before = ring.submitted;
	const serial = submitFrame(ring, natives.tracker);
	if (!serial.ok) {
		if (serial.error != NativeError.DeviceRemoved || ring.submitted == before) {
			stopOnFrame(call, serial.error);
		}
		noteRemoved();
	}
	resources.resetUploads(natives, ring.slot());
	descriptor.beginFrame(descriptors, ring);
	resources.reclaim(natives, ring.completed);
	encoding = false;
}

export function dropEncoder(): void { encoding = false; }
