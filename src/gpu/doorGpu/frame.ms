import { createCommandEncoder, end, finish, submit } from "../../webgpu/device.ms";
import { GPUCommandEncoder, GPUComputePassEncoder, GPUQueue } from "../../webgpu/types.ms";
import { GPU_TIMER_ON, timerFrameEnd, timerState } from "../gpuTimer";
import { device } from "./device";
import { stopOnOpenPass } from "./openPass";
import { endFrameStats } from "./stats";
import { endUniformFrame } from "./uniforms";

let encoder: GPUCommandEncoder = { id: 0 };

// The compute pass endComputePass left open, for the next beginComputePass to go on in: each pass
// costs the GPU a fixed time (0.1 ms on an M1, docs/PARTICLES.md) and the dispatches of one pass
// run in order as those of two do. Whatever else needs the encoder ends it first.
let lingering: GPUComputePassEncoder = { id: 0 };

export function doorLingerComputePass(open: GPUComputePassEncoder): void { lingering = open; }

export function doorTakeLingeringComputePass(): GPUComputePassEncoder {
	const open = lingering;
	lingering = { id: 0 };
	return open;
}

export function endLingering(): void {
	if (lingering.id == 0) { return; }
	lingering.end();
	lingering = { id: 0 };
}

// The queue for a write made outside a pass: a backend may copy it on the frame's own commands.
export function writeQueue(): GPUQueue {
	endLingering();
	return device.queue;
}

export function frameEncoder(): GPUCommandEncoder {
	endLingering();
	if (encoder.id == 0) { encoder = device.createCommandEncoder(); }
	return encoder;
}

export function submitCommands(): void {
	device.queue.submit(frameEncoder().finish());
	encoder = { id: 0 };
}

export function forgetCommands(): void {
	encoder = { id: 0 };
	lingering = { id: 0 };
}

let beforeSubmit: Vec<() => void> = [];

// `run` records, at the end of every frame from now on, compute that was held for the whole frame.
export function doorBeforeSubmit(run: () => void): void { beforeSubmit.push(run); }

export function doorSubmitFrame(): void {
	stopOnOpenPass("commit");
	for (const run of beforeSubmit) { run(); }
	if (timerState() == GPU_TIMER_ON) { timerFrameEnd(frameEncoder()); }
	submitCommands();
	endUniformFrame();
	endFrameStats();
}
