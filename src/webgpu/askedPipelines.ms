import { GPURenderPipelineDescriptor } from "./types.ms";
import { alive, shaderRecords } from "./pool.ms";

struct AskedPipeline {
	ticket: int32;
	descriptor: GPURenderPipelineDescriptor;
}

let issued: int32 = 0;
let waiting: Vec<AskedPipeline> = [];

export function queuePipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	issued++;
	waiting.push({ ticket: issued, descriptor: descriptor });
	return issued;
}

// How many a browser compiles at once: its GPU process also composites the page, which stands
// still under more (PlayCanvas webgpu-render-pipeline.js:177-188 @e8346e7).
export function mostCompiling(processors: int32): int32 {
	return Math.min(32, Math.max(4, processors)) as int32;
}

// Starts the `free` oldest. One whose shader module is gone by now is given up.
export function startWaiting(
	free: int32,
	start: (ticket: int32, descriptor: GPURenderPipelineDescriptor) => void,
	giveUp: (ticket: int32) => void,
): void {
	let started: int32 = 0;
	let next: int32 = 0;
	while (next < waiting.length && started < free) {
		if (shaderRecords.alive(waiting[next].descriptor.vertex.module.id)) {
			start(waiting[next].ticket, waiting[next].descriptor);
			started++;
		} else {
			giveUp(waiting[next].ticket);
		}
		next++;
	}
	if (next > 0) { waiting.splice(0, next); }
}

export function dropWaiting(): void { waiting = []; }
