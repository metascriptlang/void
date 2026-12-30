// The GPU target simTarget.ms chose, in the form the build has: compute, WebGL2's capture, or none.

import { ParticleSystem } from "./state";

// A build whose deviceCompute is constantly false (simTarget.ms, the same condition) carries
// nothing of the first.
when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || voidCpu || raiser)) {
	import { gpuTargetFor } from "./computeTarget";
	import { freeGpuTarget } from "./computeTurns";
	export { gpuTargetFor } from "./computeTarget";
	export { freeGpuTarget } from "./computeTurns";
	export { stepGpuTarget } from "./computeStep";
} else when (webgl2 && !js) {
	import { freeGpuTarget, gpuTargetFor } from "./captureTarget";
	export { freeGpuTarget, gpuTargetFor, stepGpuTarget } from "./captureTarget";
} else {
	import { stop } from "../stop";
	export function gpuTargetFor(sys: ParticleSystem): int32 {
		stop("the GPU target in a build with no compute backend");
	}
	export function freeGpuTarget(at: int32): void {}
	export function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
		stop("the GPU target in a build with no compute backend");
	}
}

// Makes the GPU target's buffers for a system that has none.
export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }

// Frees the GPU target's buffers; a later playSystem makes them again.
export function closeGpuTarget(ref sys: ParticleSystem): void {
	freeGpuTarget(leaveGpuTarget(sys));
}

// closeGpuTarget in two, for a system held in an array.
export function leaveGpuTarget(ref sys: ParticleSystem): int32 {
	const at: int32 = sys.gpuSim;
	sys.gpuSim = -1;
	return at;
}
