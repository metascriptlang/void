// Which target runs a system, picked once when the system is created (ledger
// ~/metascript/.wt/traces/void-particles/sim-target.md). Cpu and Gpu are obeyed, as Niagara's Sim
// Target is; Gpu that cannot run is an error, as Babylon refuses a GPU system the device lacks
// (particleHelper.ts:89 @dafb8b0). Auto takes the CPU on a backend whose GPU target has not passed
// particleExecutorCheck (AUTO_GPU_BACKEND), on a device that is itself a CPU implementation, when
// the device has no compute or the asset needs a part only the CPU target has, as PlayCanvas does
// (particle-emitter.js:358,562 @e8346e7), and below GPU_SIM_MIN_CAPACITY, a count threshold as
// Niagara's GPUSorting.CPUToGPUThreshold moves a stage between targets.

import { ParticleSystemAsset, ParticleSortMode, RenderAlignment, RenderMode, SimTarget, SimulationSpace } from "./asset";
import { CurveMode } from "./curve";
import { CompiledCurves } from "./compiled";
import { simCurves } from "./simTables";

// The capacity from which Auto takes the GPU: below it a system's GPU passes cost more than its
// CPU work (m1m, Metal, 2026-12-21: one system of 128 to 256 live particles costs the same frame
// on both targets; 64 systems of 256 cost 0.1 ms of GPU each; sim-target.md R5).
export const GPU_SIM_MIN_CAPACITY: int32 = 256;

export enum SimTargetError {
	// Gpu asked on a device with no compute, or in a build whose backend has none (WebGL2).
	GpuWithoutCompute,
	// Gpu asked for an asset with a part the GPU target does not run; gpuSimGap names it.
	GpuCannotRun,
}

// The facts the choice reads, apart so a test can give any of them.
export struct SimTargetFacts {
	asked: SimTarget;
	// gpuSimGap of the asset: empty when the GPU target runs all of it.
	gap: string;
	compute: boolean;
	// autoGpu of the running device.
	autoGpu: boolean;
	capacity: int32;
}

export function chooseSimTarget(f: SimTargetFacts): Result<SimTarget, SimTargetError> {
	if (f.asked == SimTarget.Cpu) { return Result.ok(SimTarget.Cpu); }
	if (f.asked == SimTarget.Gpu) {
		if (!f.compute) { return Result.err(SimTargetError.GpuWithoutCompute); }
		if (f.gap != "") { return Result.err(SimTargetError.GpuCannotRun); }
		return Result.ok(SimTarget.Gpu);
	}
	if (!f.autoGpu || f.gap != "" || !f.compute || f.capacity < GPU_SIM_MIN_CAPACITY) { return Result.ok(SimTarget.Cpu); }
	return Result.ok(SimTarget.Gpu);
}

// Whether void3d draws a system the GPU target runs; until it does, no system is put there.
export const GPU_TARGET_DRAWN: boolean = true;

// The first part of `a`, whose curves T0 compiled into `c`, that the GPU target does not run, or ""
// when it runs all of it.
export function gpuSimGap(a: ParticleSystemAsset, c: CompiledCurves): string {
	const blocks = gpuBlocksGap(a, c);
	if (blocks != "") { return blocks; }
	return GPU_TARGET_DRAWN ? "" : "void3d drawing a GPU-target system";
}

// The first part of `a` the GPU blocks of simBlocks.ms do not run, or "": every emission and shape
// T0 has, its start lifetime, speed, size and colour, scene gravity, a world-space force over
// lifetime, turbulence, size and colour over lifetime when their curves fit the GPU tables
// (simTables.ms), in world space, drawn as billboards. A start rotation waits for a stream that
// draws one: Program.Particle's instance has none.
export function gpuBlocksGap(a: ParticleSystemAsset, c: CompiledCurves): string {
	if (a.main.simulationSpace != SimulationSpace.World) { return "main.simulationSpace other than World"; }
	if (a.main.prewarm) { return "main.prewarm"; }
	if (a.main.gravityModifier.mode != CurveMode.Constant) { return "main.gravityModifier other than a constant"; }
	if (a.main.startRotation3D || a.main.startRotationZ.mode != CurveMode.Constant || a.main.startRotationZ.scalar != 0.0) { return "main.startRotation"; }
	if (a.shape.arcSpeed.mode != CurveMode.Constant) { return "shape.arcSpeed over a curve"; }
	if (a.shape.radiusSpeed.mode != CurveMode.Constant) { return "shape.radiusSpeed over a curve"; }
	if (a.velocityOverLifetime.enabled) { return "velocityOverLifetime"; }
	if (a.limitVelocityOverLifetime.enabled) { return "limitVelocityOverLifetime"; }
	if (a.inheritVelocity.enabled) { return "inheritVelocity"; }
	if (a.lifetimeByEmitterSpeed.enabled) { return "lifetimeByEmitterSpeed"; }
	if (a.forceOverLifetime.enabled && a.forceOverLifetime.space != SimulationSpace.World) { return "forceOverLifetime in local space"; }
	if (a.forceOverLifetime.enabled && a.forceOverLifetime.randomized) { return "forceOverLifetime.randomized"; }
	if (a.externalForces.enabled) { return "externalForces"; }
	if (a.colorBySpeed.enabled) { return "colorBySpeed"; }
	if (a.sizeBySpeed.enabled) { return "sizeBySpeed"; }
	if (a.rotationOverLifetime.enabled) { return "rotationOverLifetime"; }
	if (a.rotationBySpeed.enabled) { return "rotationBySpeed"; }
	if (a.noise.enabled) { return "noise"; }
	if (a.accelerations.enabled) { return "accelerations"; }
	if (a.spread.enabled) { return "spread"; }
	if (a.collision.enabled) { return "collision"; }
	if (a.trigger.enabled) { return "trigger"; }
	if (a.subEmitters.enabled) { return "subEmitters"; }
	if (a.textureSheetAnimation.enabled) { return "textureSheetAnimation"; }
	if (a.lights.enabled) { return "lights"; }
	if (a.trails.enabled) { return "trails"; }
	if (a.customData.enabled) { return "customData"; }
	if (a.renderer.sortMode != ParticleSortMode.None) { return "renderer.sortMode, which PlayCanvas also keeps on the CPU"; }
	if (a.renderer.renderMode != RenderMode.Billboard) { return "renderer.renderMode other than Billboard"; }
	if (a.renderer.alignment != RenderAlignment.View) { return "renderer.alignment other than View"; }
	if (a.space2D) { return "space2D"; }
	const curves = simCurves(a, c);
	return curves.ok ? "" : curves.error;
}

// Whether Auto may take the GPU on this build's backend: Metal (m1m, 2026-12-21) and D3D12 (a Radeon
// RX Vega, d87, 2026-12-22) have run particleExecutorCheck. A backend joins once that check passes on
// it; a forced Gpu runs on any.
when ((macos || ios || windows) && !js && !voidDummy && !voidVulkan && !voidGlCore) {
	export const AUTO_GPU_BACKEND: boolean = true;
} else {
	export const AUTO_GPU_BACKEND: boolean = false;
}

// Whether the running device has compute. A build that carries GLES 3.0 (WebGL2, Android beside its
// Vulkan, Linux under voidGles3) prints every program in it, which has no storage; the dummy backend
// runs no kernels and a Raiser guest has no device. The answer is a constant there and the GPU target
// is never chosen; system.ms and particleWriter.ms leave it out under the same condition.
when (webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser) {
	export function deviceCompute(): boolean { return false; }
	export function autoGpu(): boolean { return false; }
} else {
	import { Feature, hasDevice, hasFeature, onFallbackAdapter } from "../gpu/feature";
	export function deviceCompute(): boolean { return hasDevice() && hasFeature(Feature.Compute); }
	// Whether Auto may take the GPU on the running device: the build's backend is proven, and the
	// device is a GPU. On D3D12's WARP 65536 turbulent particles took 106 ms a frame, on the CPU
	// target 57 (d87, 2026-12-22).
	export function autoGpu(): boolean { return AUTO_GPU_BACKEND && hasDevice() && !onFallbackAdapter(); }
}
