// The GPU time of each pass of a bench's frames, read through the door's timer, printed as
// `<bench>.gpu` medians at exit, over the frames since the list of passes last changed.

import {
	doorEnableGpuTimer, doorGpuTimerFrame, doorGpuTimerPassCount, doorGpuTimerPassLabel,
	doorGpuTimerPassMs,
} from "../../src/gpu/doorGpu.ms";
import { GPU_TIMER_ON } from "../../src/gpu/gpuTimer.ms";
import { median } from "./median";

const PASSES: int32 = 16;
let lastFrame: int64 = -1;
let labels: Vec<string> = [];
let passMs: Vec<Vec<float64>> = [];
let totalMs: Vec<float64> = [];

export function startGpuPasses(bench: string): void {
	if (doorEnableGpuTimer(PASSES) != GPU_TIMER_ON) {
		console.log(`${bench}: this device has no timestamp-query`);
		unreachable;
	}
}

function samePasses(count: int32): boolean {
	if (count != (labels.length as int32)) { return false; }
	for (let i = 0; i < count; i++) {
		if (labels[i] != doorGpuTimerPassLabel(i)) { return false; }
	}
	return true;
}

export function readGpuPasses(): void {
	if (doorGpuTimerFrame() < 0 || doorGpuTimerFrame() == lastFrame) { return; }
	lastFrame = doorGpuTimerFrame();
	let total: float64 = 0.0;
	const count: int32 = doorGpuTimerPassCount();
	if (!samePasses(count)) {
		labels = [];
		passMs = [];
		totalMs = [];
		for (let i = 0; i < count; i++) {
			labels.push(doorGpuTimerPassLabel(i));
			passMs.push([]);
		}
	}
	for (let i = 0; i < count; i++) {
		passMs[i].push(doorGpuTimerPassMs(i));
		total = total + doorGpuTimerPassMs(i);
	}
	totalMs.push(total);
}

export function printGpuPasses(bench: string): void {
	if (totalMs.length == 0) { console.log(`${bench}.gpu no frame was read`); return; }
	console.log(`${bench}.gpu frames ${totalMs.length} total ${median(totalMs)} ms`);
	for (let i = 0; i < (labels.length as int32); i++) {
		console.log(`${bench}.gpu pass ${i} ${labels[i]} ${median(passMs[i])} ms`);
	}
}
