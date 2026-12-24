// The render pipelines asked of a browser, which compiles them beside the page.

import { GPURenderPipelineDescriptor } from "./types.ms";
import { alive, shaderRecords } from "./pool.ms";

struct AskedPipeline {
	ticket: int32;
	descriptor: GPURenderPipelineDescriptor;
}

struct CompilingPipeline {
	ticket: int32;
	// False once a draw made the pipeline in place.
	wanted: boolean;
}

let issued: int32 = 0;
let waiting: Vec<AskedPipeline> = [];
let compiling: Vec<CompilingPipeline> = [];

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

// Starts the oldest until `most` compile. One whose shader module is gone by now is given up.
export function startWaiting(
	most: int32, start: (ticket: int32, descriptor: GPURenderPipelineDescriptor) => void,
): void {
	while (waiting.length > 0 && compiling.length < most) {
		const next = waiting[0];
		waiting.splice(0, 1);
		if (!shaderRecords.alive(next.descriptor.vertex.module.id)) { continue; }
		compiling.push({ ticket: next.ticket, wanted: true });
		start(next.ticket, next.descriptor);
	}
}

export function pipelineWaits(ticket: int32): boolean {
	return waiting.some((one) => one.ticket == ticket) ||
		compiling.some((one) => one.ticket == ticket && one.wanted);
}

// Ends `ticket`'s compile and says whether anyone still wants what it made.
export function answerPipeline(ticket: int32): boolean {
	const at = compiling.findIndex((one) => one.ticket == ticket);
	if (at < 0) { return false; }
	const wanted = compiling[at].wanted;
	compiling.splice(at, 1);
	return wanted;
}

// A draw makes `ticket`'s pipeline in place, so nobody waits for it any more.
export function giveUpPipeline(ticket: int32): void {
	const queued = waiting.findIndex((one) => one.ticket == ticket);
	if (queued >= 0) { waiting.splice(queued, 1); }
	const at = compiling.findIndex((one) => one.ticket == ticket);
	if (at >= 0) { compiling[at].wanted = false; }
}

// With the device: what was asked of it is asked again of the next one.
export function dropPipelines(): void {
	waiting = [];
	compiling = [];
}
