import { Mat4 } from "../../math/math3d";
import { ModuleUse, SimTarget } from "../asset";
import { runParticleModule } from "../particleModule";
import { SimParticle } from "../simBlocks";
import {
	ParticleSystemError, FrameSteps, frameSteps, beginFrame, stepBy, stepWithin, stopOnCpu,
	prewarmSteps, moduleParticle, moduleInput, keepModule, recordModuleTrails, freeGpuTarget,
	leaveGpuTarget, startPlaying,
} from "../system";
import { EffectInstance } from "./instance";
import { dispatch } from "./events";
import { renewGpuTarget, closeEffectLinks, playEffectOnGpu, stepEffectOnGpu } from "./gpuPlay";

// Plays every system that is no one's sub-emitter; children emit only from their parents' events.
export function playEffect(ref effect: EffectInstance, world: Mat4): void {
	if (effect.simTarget == SimTarget.Gpu) {
		playEffectOnGpu(effect, world);
		return;
	}
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		if (!effect.roots[s]) { continue; }
		startPlaying(effect.systems[s], world);
		const warm: FrameSteps = prewarmSteps(effect.systems[s]);
		for (let k = 0; k < warm.count; k++) {
			stepBy(effect.systems[s], warm.h);
			runModules(effect, s, warm.h as float32);
		}
	}
}

export function stopEffect(ref effect: EffectInstance, clear: boolean): void {
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		stopOnCpu(effect.systems[s], clear);
		if (clear && effect.systems[s].gpuSim >= 0) { renewGpuTarget(effect, s); }
	}
}

// Frees what the GPU target holds for the effect; playEffect makes it again. Nothing to free on the
// CPU target.
export function closeEffect(ref effect: EffectInstance): void {
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		freeGpuTarget(leaveGpuTarget(effect.systems[s]));
	}
	closeEffectLinks(effect.gpuLinks);
	effect.gpuLinks = -1;
}

export function isAlive(this effect: EffectInstance): boolean {
	if (effect.simTarget == SimTarget.Gpu && effect.quiet < effect.outlives) { return true; }
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		if (effect.systems[s].isAlive()) { return true; }
	}
	return false;
}

// Advances the effect by `frameTime` with its root at `world`. Each system's `events` then holds
// what happened to its particles during the frame. Returns the live particle count; on the GPU
// target nothing is read back, so there are no events to read and the count is 0.
export function updateEffect(
	ref effect: EffectInstance, frameTime: float64, world: Mat4,
): Result<int32, ParticleSystemError> {
	if (!Number.isFinite(frameTime) || frameTime < 0.0) {
		return Result.err(ParticleSystemError.NonFiniteStep);
	}
	const frame: FrameSteps = frameSteps(effect.clock, frameTime);
	const n: int32 = effect.systems.length as int32;
	for (let s = 0; s < n; s++) {
		beginFrame(effect.systems[s], world, frame);
		effect.cursors[s] = 0;
	}
	if (effect.simTarget == SimTarget.Gpu) {
		stepEffectOnGpu(effect, frame);
		return Result.ok(0);
	}
	for (let k = 0; k < frame.count; k++) {
		for (let s = 0; s < n; s++) {
			const h: float32 = stepWithin(effect.systems[s], frame, k);
			runModules(effect, s, h);
			dispatch(effect, s);
		}
	}
	let count: int32 = 0;
	for (let s = 0; s < n; s++) { count = count + effect.systems[s].count; }
	return Result.ok(count);
}

function runModules(ref effect: EffectInstance, s: int32, h: float32): void {
	for (let u = 0; u < (effect.systems[s].asset.modules.length as int32); u++) {
		const use: ModuleUse = effect.systems[s].asset.modules[u];
		for (let i = 0; i < effect.systems[s].count; i++) {
			const p: SimParticle = moduleParticle(effect.systems[s], i);
			const input = moduleInput(effect.systems[s], use, i, p, h);
			const after: SimParticle = runParticleModule(use.module, p, input);
			keepModule(effect.systems[s], i, after);
		}
	}
	recordModuleTrails(effect.systems[s]);
}
