// The GPU target simTarget.ms chose, in the form the build has: compute, WebGL2's capture, or none.
// A build whose deviceCompute is constantly false (simTarget.ms, the same condition) carries nothing
// of the first.

import { ParticleSystem } from "./state";

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	export {
		openGpuTarget, gpuTargetFor, closeGpuTarget, leaveGpuTarget, freeGpuTarget, stepGpuTarget,
	} from "./computeTarget";
} else when (webgl2 && !js) {
	export {
		openGpuTarget, gpuTargetFor, closeGpuTarget, leaveGpuTarget, freeGpuTarget, stepGpuTarget,
	} from "./captureTarget";
} else {
	export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }
	export function gpuTargetFor(sys: ParticleSystem): int32 {
		console.log("particles: the GPU target in a build with no compute backend");
		unreachable;
	}
	export function closeGpuTarget(ref sys: ParticleSystem): void {}
	export function leaveGpuTarget(ref sys: ParticleSystem): int32 { return -1; }
	export function freeGpuTarget(at: int32): void {}
	export function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
		console.log("particles: the GPU target in a build with no compute backend");
		unreachable;
	}
}
