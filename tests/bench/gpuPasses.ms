// The GPU time of each pass of a bench's frames, read through the door's timer, printed as
// `<bench>.gpu` medians at exit.

import {
	doorEnableGpuTimer, doorGpuTimerFrame, doorGpuTimerPassCount, doorGpuTimerPassLabel,
	doorGpuTimerPassMs,
} from "../../src/gpu/doorGpu.ms";
import { GPU_TIMER_ON } from "../../src/gpu/gpuTimer.ms";

const PASSES: int32 = 16;
let lastFrame: int64 = -1;
let labels: Vec<string> = [];
let passMs: Vec<Vec<float64>> = [];
let totalMs: Vec<float64> = [];

function median(samples: Readonly<Span<float64>>): float64 {
	let sorted: Vec<float64> = [...samples];
	sorted.sortBy((a: float64, b: float64): number => a - b);
	return sorted[(sorted.length as int32) / 2];
}

export function startGpuPasses(bench: string): void {
	if (doorEnableGpuTimer(PASSES) != GPU_TIMER_ON) {
		console.log(`${bench}: this device has no timestamp-query`);
		unreachable;
	}
}

export function readGpuPasses(): void {
	if (doorGpuTimerFrame() < 0 || doorGpuTimerFrame() == lastFrame) { return; }
	lastFrame = doorGpuTimerFrame();
	let total: float64 = 0.0;
	const count: int32 = doorGpuTimerPassCount();
	for (let i = 0; i < count; i++) {
		if (i == (labels.length as int32)) {
			labels.push(doorGpuTimerPassLabel(i));
			passMs.push([]);
		}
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
