import { onPlaced } from "../shape";
import { ParticleEffect, ParticleSystemAsset, SimTarget } from "../asset";
import { cpuSimGap } from "../collision";
import { compileCurves } from "../compiled";
import { GPU_SIM_MIN_CAPACITY, autoGpu, deviceCompute, gpuSimGap } from "../simTarget";
import { ParticleSystemError } from "../system";
import { EffectErrorKind, EffectError } from "./instance";
import { linkGap } from "./gpuPlay";

// The part of an effect the GPU target does not run, or "".
export function gpuEffectGap(effect: ParticleEffect): string {
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		const asset: ParticleSystemAsset = effect.systems[s];
		const compiled = compileCurves(asset);
		if (!compiled.ok) { return `system ${s}'s curves`; }
		const gap = gpuSimGap(asset, compiled.value);
		if (gap != "") { return `system ${s}: ${gap}`; }
		if (!asset.subEmitters.enabled) { continue; }
		for (const entry of asset.subEmitters.subEmitters) {
			if (entry.system <= s || entry.system >= (effect.systems.length as int32)) { continue; }
			const child: Borrow<ParticleSystemAsset> = effect.systems[entry.system];
			if (onPlaced(child.shape)) {
				return `system ${entry.system}: a sub-emitter that spawns on what the app placed`;
			}
			const link = linkGap(entry, child.emission.bursts.length as int32);
			if (link != "") { return `system ${s}: ${link}`; }
		}
	}
	return "";
}

// Gpu when a system asks for it or only the GPU runs it, which every part of the effect must then
// allow. Auto takes it under a single system's conditions, its capacity then the mean of the
// effect's, since each system brings passes of its own.
export function effectTarget(effect: ParticleEffect): Result<SimTarget, EffectError> {
	let asked: int32 = -1;
	let cpu: boolean = false;
	let gpuOnly: int32 = -1;
	let capacity: int64 = 0;
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		const asset: Borrow<ParticleSystemAsset> = effect.systems[s];
		if (asset.simTarget == SimTarget.Gpu && asked < 0) { asked = s; }
		if (asset.simTarget == SimTarget.Cpu) { cpu = true; }
		if (gpuOnly < 0 && cpuSimGap(asset) != "") { gpuOnly = s; }
		capacity += asset.main.maxParticles;
	}
	if (cpu && gpuOnly >= 0) {
		return Result.err({
			kind: EffectErrorKind.System, system: gpuOnly,
			cause: ParticleSystemError.CpuTargetCannotRun,
		});
	}
	if (asked < 0) { asked = gpuOnly; }
	if (asked < 0) {
		const pays: boolean = capacity >= (GPU_SIM_MIN_CAPACITY as int64) * effect.systems.length;
		return Result.ok(
			!cpu && pays && deviceCompute() && autoGpu() && gpuEffectGap(effect) == ""
				? SimTarget.Gpu
				: SimTarget.Cpu,
		);
	}
	if (deviceCompute() && !cpu && gpuEffectGap(effect) == "") { return Result.ok(SimTarget.Gpu); }
	return Result.err({
		kind: EffectErrorKind.System, system: asked,
		cause: deviceCompute()
			? ParticleSystemError.GpuTargetCannotRun
			: ParticleSystemError.GpuTargetWithoutCompute,
	});
}
