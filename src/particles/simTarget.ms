// Which target runs a system, picked once when the system is created (ledger
// ~/metascript/.wt/traces/void-particles/sim-target.md). Cpu and Gpu are obeyed, as Niagara's Sim
// Target is; Gpu that cannot run is an error, as Babylon refuses a GPU system the device lacks
// (particleHelper.ts:89 @dafb8b0). Auto takes the CPU on a backend whose GPU target has not passed
// particleExecutorCheck (AUTO_GPU_BACKEND), on a device that is itself a CPU implementation, when
// the device has no compute or the asset needs a part only the CPU target has, as PlayCanvas does
// (particle-emitter.js:358,562 @e8346e7), and below GPU_SIM_MIN_CAPACITY, a count threshold as
// Niagara's GPUSorting.CPUToGPUThreshold moves a stage between targets.

import {
	ParticleSystemAsset, RingBufferMode, SimTarget, SubEmitterType, TriggerAction, TriggerModule,
} from "./asset";
import { EVENT_ROWS, PARTICLE_COLUMNS, columnStride } from "./columns";
import { colliderTable } from "./collision";
import { CompiledCurves } from "./compiled";
import { simCurves } from "./simTables";
import { trailGap } from "./trailTables";

// The capacity from which Auto takes the GPU: below it a system's GPU passes cost more than its CPU
// work (m1m, Metal, 2026-12-21: one system of 128 to 256 live particles costs the same frame on
// both targets; 64 systems of 256 cost 0.1 ms of GPU each; sim-target.md R5). D3D12 agrees, and so
// does Vulkan (an RTX 5090, 2026-12-23: at 256 turbulent 1.42 ms against 1.30, plain 1.37 against
// 1.35); GL core draws the CPU's rows sooner, and at 512 turbulent particles costs 0.32 ms there
// against 0.42 on the GPU, at 1024 0.50 against 0.37 (a Radeon RX Vega, d87, 2026-12-23). Chrome
// agrees with GL core on both of its backends (m1m, 2026-12-23; sim-target.md R15).
when (voidGlCore || webgl2 || webgpu) {
	export const GPU_SIM_MIN_CAPACITY: int32 = 1024;
} else {
	export const GPU_SIM_MIN_CAPACITY: int32 = 256;
}

export enum SimTargetError {
	// Gpu asked on a device with no compute, or in a build whose backend has none (WebGL2).
	GpuWithoutCompute,
	// Gpu asked for an asset with a part the GPU target does not run; gpuSimGap names it.
	GpuCannotRun,
	// Cpu asked for an asset with a part only the GPU runs; cpuSimGap (collision.ms) names it.
	CpuCannotRun,
}

// The facts the choice reads, apart so a test can give any of them.
export struct SimTargetFacts {
	asked: SimTarget;
	// gpuSimGap of the asset: empty when the GPU target runs all of it.
	gap: string;
	// cpuSimGap of the asset: empty when the CPU target runs all of it.
	cpuGap: string;
	compute: boolean;
	// autoGpu of the running device.
	autoGpu: boolean;
	capacity: int32;
}

export function chooseSimTarget(f: SimTargetFacts): Result<SimTarget, SimTargetError> {
	if (f.asked == SimTarget.Cpu) {
		return f.cpuGap == "" ? Result.ok(SimTarget.Cpu) : Result.err(SimTargetError.CpuCannotRun);
	}
	if (f.asked == SimTarget.Gpu || f.cpuGap != "") {
		if (!f.compute) { return Result.err(SimTargetError.GpuWithoutCompute); }
		if (f.gap != "") { return Result.err(SimTargetError.GpuCannotRun); }
		return Result.ok(SimTarget.Gpu);
	}
	if (!f.autoGpu || f.gap != "" || !f.compute || f.capacity < GPU_SIM_MIN_CAPACITY) {
		return Result.ok(SimTarget.Cpu);
	}
	return Result.ok(SimTarget.Gpu);
}

// Whether void3d draws a system the GPU target runs; until it does, no system is put there.
export const GPU_TARGET_DRAWN: boolean = true;

// The first part of `a`, whose curves T0 compiled into `c`, that the GPU target does not run, or ""
// when it runs all of it.
export function gpuSimGap(a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>): string {
	const blocks = gpuBlocksGap(a, c);
	if (blocks != "") { return blocks; }
	const held = deviceGap(a);
	if (held != "") { return held; }
	return GPU_TARGET_DRAWN ? "" : "void3d drawing a GPU-target system";
}

export function interacts(a: Borrow<ParticleSystemAsset>): boolean {
	return a.externalForces.enabled || a.accelerations.enabled || a.vectorField.enabled
		|| a.conformToSphere.enabled || a.conformToSdf.enabled || a.collision.enabled
		|| a.trigger.enabled;
}

// Why no shader could bind the largest buffer of `a`, its columns or its events, where a binding
// holds `limit` bytes, or "".
export function bufferGap(a: Borrow<ParticleSystemAsset>, limit: float64): string {
	let kinds = 0 as BitSet<SubEmitterType>;
	if (a.subEmitters.enabled) {
		for (const entry of a.subEmitters.subEmitters) { kinds = kinds.incl(entry.subEmitterType); }
	}
	const slots = columnStride(a.main.maxParticles) as float64;
	const bytes: float64 = slots * Math.max(PARTICLE_COLUMNS * 4, kinds.size() * EVENT_ROWS * 16);
	if (bytes <= limit) { return ""; }
	const asked = `main.maxParticles ${a.main.maxParticles}, which takes ${bytes} bytes`;
	return `${asked} in one buffer, past the ${limit} a shader binds here`;
}

// The first part of `a` the GPU kernels do not run, or "". What is left to the CPU is what the app
// reads or lists there, which Unity's and Unreal's GPU particles leave out too, Shuriken's ring
// buffer, and what Godot has for 2D.
export function gpuBlocksGap(a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>): string {
	if (a.main.ringBufferMode != RingBufferMode.Disabled) {
		return "main.ringBufferMode, which replaces the oldest particle";
	}
	if (a.spread.enabled) { return "spread"; }
	if (a.space2D) { return "space2D"; }
	if (a.lights.enabled) { return "lights, which the scene's CPU light list holds"; }
	if (a.customData.enabled) { return "customData, which the app reads from the CPU's columns"; }
	if (a.collision.enabled && a.collision.sendCollisionMessages) {
		return "collision.sendCollisionMessages, which the app reads on the CPU";
	}
	if (a.trigger.enabled && calls(a.trigger)) {
		return "a trigger's Callback, which the app reads on the CPU";
	}
	const surfaces = colliderTable(a, []);
	if (!surfaces.ok) { return surfaces.error; }
	const trails = trailGap(a, c, a.main.maxParticles, 1.0 / 60.0);
	if (trails != "") { return trails; }
	const curves = simCurves(a, c);
	return curves.ok ? "" : curves.error;
}

function calls(t: Borrow<TriggerModule>): boolean {
	return t.enter == TriggerAction.Callback || t.exit == TriggerAction.Callback
		|| t.inside == TriggerAction.Callback || t.outside == TriggerAction.Callback;
}

// Whether Auto may take the GPU on this build's backend: Metal (m1m, 2026-12-21) and D3D12 (a
// Radeon RX Vega, d87, 2026-12-22) have run particleExecutorCheck, and so has GL core on the same
// Radeon under Windows (2026-12-23). A browser reads no buffer back at once, so there
// tests/integration/particleScene.ms holds the two targets' pictures together. Vulkan ran the check
// on an RTX 5090 under Linux and on the Radeon (2026-12-23); Android's has not. A backend joins
// once its check passes on it and a bench gives its threshold. A forced Gpu runs on every GL with
// compute.
when (
	((macos && !voidGlCore) || ios || windows || (linux && voidVulkan) || webgl2 || webgpu)
		&& !js && !voidDummy && !voidCpu
) {
	export const AUTO_GPU_BACKEND: boolean = true;
} else {
	export const AUTO_GPU_BACKEND: boolean = false;
}

// Whether the running device has compute. A build that carries GLES 3.0 (WebGL2, Android beside its
// Vulkan, Linux under voidGles3) prints every program in it, which has no storage; the dummy
// backend runs no kernels and a Raiser guest has no device. The answer is a constant there and the
// GPU target is never chosen; system.ms and particleWriter.ms leave it out under the same
// condition.
when (webgl2 && !js) {
	import { ParticleSortMode, RenderMode } from "./asset";
	import { onPlaced } from "./shape";
	import { hasDevice, onFallbackAdapter } from "../gpu/feature";
	export function deviceCompute(): boolean { return false; }
	// The WebGL2 build steps a system by transform feedback (gpuFeedback.ms).
	export function deviceSimulates(): boolean { return hasDevice(); }
	export function autoGpu(): boolean {
		return AUTO_GPU_BACKEND && hasDevice() && !onFallbackAdapter();
	}
	function deviceGap(a: Borrow<ParticleSystemAsset>): string {
		if (interacts(a)) {
			return "collisions, triggers and fields, which WebGL2's stages do not read";
		}
		if (onPlaced(a.shape)) {
			return "a spawn on a mesh, a distance field or depth, "
				+ "which WebGL2's stages do not read";
		}
		if (a.trails.enabled) { return "trails, which need compute"; }
		if (a.subEmitters.enabled) { return "sub-emitters, which need compute"; }
		if (a.modules.length > 0) { return "a module of the app's, which needs compute"; }
		if (a.renderer.renderMode == RenderMode.Mesh) {
			return "mesh particles, which need compute";
		}
		if (a.renderer.sortMode != ParticleSortMode.None) {
			return "renderer.sortMode, which needs compute";
		}
		return "";
	}
} else when (webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || voidCpu || raiser) {
	export function deviceCompute(): boolean { return false; }
	export function deviceSimulates(): boolean { return false; }
	export function autoGpu(): boolean { return false; }
	function deviceGap(_a: Borrow<ParticleSystemAsset>): string { return ""; }
} else {
	import {
		Feature, hasDevice, hasFeature, largestStorageBinding, onFallbackAdapter,
	} from "../gpu/feature";
	function deviceGap(a: Borrow<ParticleSystemAsset>): string {
		return deviceCompute() ? bufferGap(a, largestStorageBinding() as float64) : "";
	}
	export function deviceCompute(): boolean { return hasDevice() && hasFeature(Feature.Compute); }
	export function deviceSimulates(): boolean { return deviceCompute(); }
	// Whether Auto may take the GPU on the running device: the build's backend is proven, and the
	// device is a GPU. On D3D12's WARP 65536 turbulent particles took 106 ms a frame, on the CPU
	// target 57 (d87, 2026-12-22).
	export function autoGpu(): boolean {
		return AUTO_GPU_BACKEND && hasDevice() && !onFallbackAdapter();
	}
}
