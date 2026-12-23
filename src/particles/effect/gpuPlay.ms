import { Mat4 } from "../../math/math3d";
import { SubEmitter } from "../asset";
import { CompiledCurves } from "../compiled";
import {
	ParticleSystem, FrameSteps, freeGpuTarget, gpuTargetFor, leaveGpuTarget, startPlaying,
} from "../system";
import { EffectLink, EffectInstance } from "./instance";

export function renewGpuTarget(ref effect: EffectInstance, s: int32): void {
	freeGpuTarget(leaveGpuTarget(effect.systems[s]));
	effect.systems[s].gpuSim = gpuTargetFor(effect.systems[s]);
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	import { GpuLink, gpuLink, gpuLinkGap } from "../gpuEvents";
	import { GpuStep, advanceForGpu, emitWithinGpu, runGpuStep } from "../system";

	let effectLinks: Vec<Vec<GpuLink>> = [];
	let effectLinksFree: Vec<int32> = [];

	export function linkGap(entry: SubEmitter, bursts: int32): string {
		return gpuLinkGap(entry, bursts);
	}

	function openEffectLinks(links: Vec<EffectLink>, systems: Vec<ParticleSystem>): int32 {
		let made: Vec<GpuLink> = [];
		for (let l = 0; l < (links.length as int32); l++) {
			const link: EffectLink = links[l];
			const child = link.entry.system;
			const curves: CompiledCurves = systems[child].curves;
			const one = gpuLink(
				link.entry, l, link.birth, systems[link.parent].stride, systems[child].capacity,
				curves,
			);
			if (!one.ok) {
				console.log(`particles: ${one.error}`);
				unreachable;
			}
			made.push(one.value);
		}
		if (effectLinksFree.length > 0) {
			const at = effectLinksFree[effectLinksFree.length - 1];
			effectLinksFree.length = effectLinksFree.length - 1;
			effectLinks[at] = made;
			return at;
		}
		effectLinks.push(made);
		return (effectLinks.length as int32) - 1;
	}

	export function closeEffectLinks(at: int32): void {
		if (at < 0) { return; }
		effectLinks[at] = [];
		effectLinksFree.push(at);
	}

	export function playEffectOnGpu(ref effect: EffectInstance, world: Mat4): void {
		effect.quiet = 0.0;
		if (effect.gpuLinks < 0) {
			effect.gpuLinks = openEffectLinks(effect.links, effect.systems);
		}
		for (let s = 0; s < (effect.systems.length as int32); s++) {
			renewGpuTarget(effect, s);
			effect.systems[s].world = world;
			effect.systems[s].placed = true;
			if (effect.roots[s]) { startPlaying(effect.systems[s], world); }
		}
	}

	// Each system's step hands its events to its children before they step, as dispatch does.
	export function stepEffectOnGpu(ref effect: EffectInstance, frame: FrameSteps): void {
		let systems: Vec<ParticleSystem> = move effect.systems;
		for (let k = 0; k < frame.count; k++) {
			for (let s = 0; s < (systems.length as int32); s++) {
				if (systems[s].gpuSim < 0) { continue; }
				const step: GpuStep = advanceForGpu(systems[s], frame, k);
				runGpuStep(step);
				for (let l = 0; l < (effect.links.length as int32); l++) {
					if (effect.links[l].parent != s) { continue; }
					const child = effect.links[l].entry.system;
					emitWithinGpu(
						step.sim, systems[child].gpuSim, effectLinks[effect.gpuLinks][l],
						systems[s].stepIndex,
					);
				}
			}
		}
		let playing: boolean = false;
		for (let s = 0; s < (systems.length as int32); s++) {
			playing = playing || systems[s].playing;
		}
		effect.quiet = playing ? 0.0 : effect.quiet + frame.h * (frame.count as float64);
		effect.systems = move systems;
	}
} else {
	export function linkGap(entry: SubEmitter, bursts: int32): string {
		return "the GPU target in a build with no compute backend";
	}
	export function closeEffectLinks(at: int32): void {}
	export function playEffectOnGpu(ref effect: EffectInstance, world: Mat4): void {}
	export function stepEffectOnGpu(ref effect: EffectInstance, frame: FrameSteps): void {}
}
