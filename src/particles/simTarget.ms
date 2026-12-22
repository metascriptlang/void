// Which target runs a system, picked once when the system is created (ledger
// ~/metascript/.wt/traces/void-particles/sim-target.md). Cpu and Gpu are obeyed, as Niagara's Sim
// Target is; Gpu that cannot run is an error, as Babylon refuses a GPU system the device lacks
// (particleHelper.ts:89 @dafb8b0). Auto takes the CPU on a backend whose GPU target has not passed
// particleExecutorCheck (AUTO_GPU_BACKEND), when the device has no compute or the asset
// needs a part only the CPU target has, as PlayCanvas does (particle-emitter.js:358,562
// @e8346e7), and below GPU_SIM_MIN_CAPACITY, a count threshold as Niagara's
// GPUSorting.CPUToGPUThreshold moves a stage between targets.

import { ParticleSystemAsset, ParticleSortMode, RenderAlignment, RenderMode, ShapeType, SimTarget, SimulationSpace } from "./asset";
import { CurveMode, GradientKind, MinMaxCurve } from "./curve";
import { compileCurves } from "./compiled";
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
	// AUTO_GPU_BACKEND of the build.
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

function constantOrTwo(c: MinMaxCurve): boolean {
	return c.mode == CurveMode.Constant || c.mode == CurveMode.TwoConstants;
}

// Whether void3d draws a system the GPU target runs; until it does, no system is put there.
export const GPU_TARGET_DRAWN: boolean = true;

// The first part of `a` the GPU target does not run, or "" when it runs all of it.
export function gpuSimGap(a: ParticleSystemAsset): string {
	const blocks = gpuBlocksGap(a);
	if (blocks != "") { return blocks; }
	return GPU_TARGET_DRAWN ? "" : "void3d drawing a GPU-target system";
}

// The first part of `a` the GPU blocks of simBlocks.ms do not run, or "": a point emitter with a
// constant rate, lifetimes between two constants, a constant speed and start size, scene gravity,
// a world-space force over lifetime, turbulence, size and colour over lifetime when their curves fit
// the GPU table (simTables.ms), in world space, drawn as billboards.
export function gpuBlocksGap(a: ParticleSystemAsset): string {
	if (a.main.simulationSpace != SimulationSpace.World) { return "main.simulationSpace other than World"; }
	if (a.main.prewarm) { return "main.prewarm"; }
	if (a.main.simulationSpeed != 1.0) { return "main.simulationSpeed other than 1"; }
	if (!constantOrTwo(a.main.startLifetime)) { return "main.startLifetime over a curve"; }
	if (a.main.startSpeed.mode != CurveMode.Constant) { return "main.startSpeed other than a constant"; }
	if (a.main.gravityModifier.mode != CurveMode.Constant) { return "main.gravityModifier other than a constant"; }
	if (a.main.startDelay.mode != CurveMode.Constant || a.main.startDelay.scalar != 0.0) { return "main.startDelay"; }
	if (a.main.startRotation3D || a.main.startRotationZ.mode != CurveMode.Constant || a.main.startRotationZ.scalar != 0.0) { return "main.startRotation"; }
	if (a.main.startSizeX.mode != CurveMode.Constant || (a.main.startSize3D &&
		(a.main.startSizeY.mode != CurveMode.Constant || a.main.startSizeZ.mode != CurveMode.Constant))) {
		return "main.startSize other than constants";
	}
	if (a.main.startColor.mode != GradientKind.Color) { return "main.startColor other than one colour"; }
	if (a.emission.bursts.length > 0) { return "emission.bursts"; }
	if (a.emission.rateOverTime.mode != CurveMode.Constant) { return "emission.rateOverTime other than a constant"; }
	if (a.emission.rateOverDistance.mode != CurveMode.Constant || a.emission.rateOverDistance.scalar != 0.0) { return "emission.rateOverDistance"; }
	if (a.shape.enabled && !(a.shape.shapeType == ShapeType.Sphere && a.shape.radius == 0.0)) { return "shape other than a point"; }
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
	if (a.sizeOverLifetime.enabled || a.colorOverLifetime.enabled || a.turbulence.enabled || a.forceOverLifetime.enabled) {
		const curves = compileCurves(a);
		if (!curves.ok) { return "curves that do not compile"; }
		const looks = simCurves(a, curves.value);
		if (!looks.ok) { return looks.error; }
	}
	return "";
}

// Whether Auto may take the GPU on this build's backend: only Metal has run particleExecutorCheck
// (m1m, 2026-12-21). A backend joins once that check passes on it; a forced Gpu runs on any.
when ((macos || ios) && !js && !voidDummy && !voidVulkan && !voidGlCore) {
	export const AUTO_GPU_BACKEND: boolean = true;
} else {
	export const AUTO_GPU_BACKEND: boolean = false;
}

// Whether the running device has compute. A WebGL2 build has no compute backend, the dummy backend
// runs no kernels and a Raiser guest has no device, so the answer is a constant there and the GPU
// target is never chosen.
when (webgl2 || voidDummy || raiser) {
	export function deviceCompute(): boolean { return false; }
} else {
	import { Feature, hasDevice, hasFeature } from "../gpu/feature";
	export function deviceCompute(): boolean { return hasDevice() && hasFeature(Feature.Compute); }
}
