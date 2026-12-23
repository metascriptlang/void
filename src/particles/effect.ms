// A ParticleEffect played as one thing: its systems step together on one clock, and each step
// hands the parent's events to its sub-emitters before the children step, so a child is born in
// the step its parent's particle died, collided or was born (tests/unity/goldens/subemitter_*).

import { onPlaced } from "./shape";
import { Vec3, vec3, Mat4 } from "../math/math3d";
import { ModuleUse, ParticleEffect, ParticleSystemAsset, SimTarget, SubEmitter, SubEmitterType } from "./asset";
import { cpuSimGap } from "./collision";
import { runParticleModule } from "./particleModule";
import { SimParticle } from "./simBlocks";
import { CompiledMinMaxCurve, CurveMode, unitDraw } from "./curve";
import { CompiledCurves, compileCurves } from "./compiled";
import { GPU_SIM_MIN_CAPACITY, autoGpu, deviceCompute, gpuSimGap } from "./simTarget";
import {
	ParticleSystem, ParticleSystemError, ParticleEvent, StepClock, FrameSteps, MAX_BIRTH_LINKS,
	DRAW_SUB_EMITTER, frameSteps, beginFrame, stepBy, stepWithin, stopOnCpu, prewarmSteps, spawnFromEvent,
	moduleParticle, moduleInput, keepModule, recordModuleTrails,
	eventOf, mix, freeGpuTarget, gpuTargetFor, leaveGpuTarget, startPlaying, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z,
} from "./system";

export enum EffectErrorKind {
	// A system failed to build; `cause` says why.
	System,
	// A sub-emitter names no system after its parent: children step after their parents.
	ChildOrder,
	// Parent and child simulate in different spaces.
	SpaceMismatch,
	// An event child emits over time or distance, or has a burst after time 0; only a Birth child's
	// rate has a meaning (per parent particle).
	ChildEmission,
	TooManyBirthLinks,
	// A system is the child of a Manual sub-emitter but triggerSubEmitter names another entry.
	NotASubEmitter,
	// triggerSubEmitter names a slot past the parent's live particles.
	NoParticle,
}

export struct EffectError {
	kind: EffectErrorKind;
	system: int32;
	cause: ParticleSystemError;
}

// One sub-emitter entry of a parent system.
struct EffectLink {
	parent: int32;
	entry: SubEmitter;
	// The parent's Birth link this entry owns, else -1.
	birth: int32;
}

export struct EffectInstance {
	systems: Vec<ParticleSystem>;
	clock: StepClock;
	links: Vec<EffectLink>;
	// Per system: whether it plays on its own, and the first event not yet handed to children.
	roots: Vec<boolean>;
	cursors: Vec<int32>;
	// The target every system runs on: events pass between systems of one target only.
	simTarget: SimTarget;
	// Its links' kernels while the GPU target plays it (openEffectLinks), else -1.
	gpuLinks: int32;
	// On the GPU target: seconds since the last root stopped, and how long its children can outlive it.
	quiet: float64;
	outlives: float64;
}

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
// allow. Auto takes it under a single system's conditions, its capacity then the mean of the effect's,
// since each system brings passes of its own.
function effectTarget(effect: ParticleEffect): Result<SimTarget, EffectError> {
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
		return Result.err({ kind: EffectErrorKind.System, system: gpuOnly, cause: ParticleSystemError.CpuTargetCannotRun });
	}
	if (asked < 0) { asked = gpuOnly; }
	if (asked < 0) {
		const pays: boolean = capacity >= (GPU_SIM_MIN_CAPACITY as int64) * effect.systems.length;
		return Result.ok(!cpu && pays && deviceCompute() && autoGpu() && gpuEffectGap(effect) == "" ? SimTarget.Gpu : SimTarget.Cpu);
	}
	if (deviceCompute() && !cpu && gpuEffectGap(effect) == "") { return Result.ok(SimTarget.Gpu); }
	return Result.err({
		kind: EffectErrorKind.System, system: asked,
		cause: deviceCompute() ? ParticleSystemError.GpuTargetCannotRun : ParticleSystemError.GpuTargetWithoutCompute,
	});
}

function effectError(kind: EffectErrorKind, system: int32): EffectError {
	return { kind: kind, system: system, cause: ParticleSystemError.EmptyRange };
}

function emitsNothing(c: CompiledMinMaxCurve): boolean {
	return c.scalar == 0.0 && (c.mode != CurveMode.TwoConstants || c.minScalar == 0.0);
}

function systemsFor(
	effect: ParticleEffect, target: SimTarget, seed: uint32,
): Result<Vec<ParticleSystem>, EffectError> {
	let systems: Vec<ParticleSystem> = [];
	for (let s = 0; s < (effect.systems.length as int32); s++) {
		let asset = effect.systems[s];
		asset.simTarget = target;
		const made = ParticleSystem.create(asset, mix(seed, s as uint32));
		if (!made.ok) {
			return Result.err({ kind: EffectErrorKind.System, system: s, cause: made.error });
		}
		systems.push(made.value);
	}
	return Result.ok(systems);
}

// Refuses what a sub-emitter cannot be to its parent, `curves` the child's.
function checkChild(
	parent: ParticleSystemAsset, child: ParticleSystemAsset, entry: SubEmitter, curves: CompiledCurves,
): Result<void, EffectError> {
	if (child.main.simulationSpace != parent.main.simulationSpace) {
		return Result.err(effectError(EffectErrorKind.SpaceMismatch, entry.system));
	}
	for (const burst of child.emission.bursts) {
		if (burst.time != 0.0) {
			return Result.err(effectError(EffectErrorKind.ChildEmission, entry.system));
		}
	}
	const emits: boolean =
		!emitsNothing(curves.rateOverTime) || !emitsNothing(curves.rateOverDistance);
	if (entry.subEmitterType != SubEmitterType.Birth && emits) {
		return Result.err(effectError(EffectErrorKind.ChildEmission, entry.system));
	}
	return Result.ok(null);
}

// Has a parent keep the events its sub-emitter of `kind` is born from.
function wantEvents(ref parent: ParticleSystem, kind: SubEmitterType): void {
	match (kind) {
		SubEmitterType.Death => { parent.wantDeath = true; },
		SubEmitterType.Collision => { parent.wantCollision = true; },
		SubEmitterType.Trigger => { parent.wantTrigger = true; },
		SubEmitterType.Birth => {},
		SubEmitterType.Manual => {},
	}
}

function linkSystems(
	effect: ParticleEffect, target: SimTarget, ref systems: Vec<ParticleSystem>,
	ref roots: Vec<boolean>,
): Result<Vec<EffectLink>, EffectError> {
	let links: Vec<EffectLink> = [];
	for (let p = 0; p < (systems.length as int32); p++) {
		const parent: ParticleSystemAsset = effect.systems[p];
		if (!parent.subEmitters.enabled) { continue; }
		for (const entry of parent.subEmitters.subEmitters) {
			const child: int32 = entry.system;
			if (child <= p || child >= (systems.length as int32)) {
				return Result.err(effectError(EffectErrorKind.ChildOrder, p));
			}
			try checkChild(parent, effect.systems[child], entry, systems[child].curves);
			roots[child] = false;
			systems[child].bears = target == SimTarget.Gpu;
			let birth: int32 = -1;
			if (entry.subEmitterType == SubEmitterType.Birth) {
				birth = systems[p].births.length as int32;
				if (birth >= MAX_BIRTH_LINKS) {
					return Result.err(effectError(EffectErrorKind.TooManyBirthLinks, p));
				}
				systems[p].births.push({
					rate: systems[child].curves.rateOverTime,
					distanceRate: systems[child].curves.rateOverDistance,
				});
			}
			wantEvents(systems[p], entry.subEmitterType);
			links.push({ parent: p, entry, birth });
		}
	}
	return Result.ok(links);
}

export function create(
	this typeof EffectInstance, effect: ParticleEffect, seed: uint32,
): Result<EffectInstance, EffectError> {
	const target: SimTarget = try effectTarget(effect);
	let systems: Vec<ParticleSystem> = try systemsFor(effect, target, seed);
	let roots: Vec<boolean> = [];
	let cursors: Vec<int32> = [];
	for (let s = 0; s < (systems.length as int32); s++) {
		roots.push(true);
		cursors.push(0);
	}
	const links: Vec<EffectLink> = try linkSystems(effect, target, systems, roots);
	let outlives: float64 = 0.0;
	for (let s = 0; s < (systems.length as int32); s++) {
		if (!roots[s]) { outlives = outlives + systems[s].curves.startLifetime.maxValue(); }
	}
	return Result.ok({
		systems,
		clock: { fixedStep: 1.0 / 60.0, maxSubSteps: 8, maxFrameTime: 0.1, remainder: 0.0 },
		links,
		roots,
		cursors,
		simTarget: target,
		gpuLinks: -1,
		quiet: 0.0,
		outlives,
	});
}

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

function renewGpuTarget(ref effect: EffectInstance, s: int32): void {
	freeGpuTarget(leaveGpuTarget(effect.systems[s]));
	effect.systems[s].gpuSim = gpuTargetFor(effect.systems[s]);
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
	for (let s = 0; s < (effect.systems.length as int32); s++) { freeGpuTarget(leaveGpuTarget(effect.systems[s])); }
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
// what happened to its particles during the frame. Returns the live particle count; on the GPU target
// nothing is read back, so there are no events to read and the count is 0.
export function updateEffect(ref effect: EffectInstance, frameTime: float64, world: Mat4): Result<int32, ParticleSystemError> {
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

// Hands system `s`'s new events to the sub-emitters that consume them.
function dispatch(ref effect: EffectInstance, s: int32): void {
	const end: int32 = effect.systems[s].events.length as int32;
	for (let e = effect.cursors[s]; e < end; e++) {
		const event: ParticleEvent = effect.systems[s].events[e];
		for (let l = 0; l < (effect.links.length as int32); l++) {
			const link: EffectLink = effect.links[l];
			if (link.parent != s || link.entry.subEmitterType != event.kind) { continue; }
			if (event.kind == SubEmitterType.Birth && event.link != link.birth) { continue; }
			emitChild(effect, link, l, event, effect.systems[s].stepIndex);
		}
	}
	effect.cursors[s] = end;
}

function emitChild(ref effect: EffectInstance, link: EffectLink, l: int32, event: ParticleEvent, stepIndex: uint32): void {
	// Keyed by the particle, the entry and the step, so a replay draws the same children.
	const key: uint32 = mix(mix(mix(event.seed, l as uint32), stepIndex), event.count as uint32);
	if (unitDraw(key, DRAW_SUB_EMITTER) >= link.entry.emitProbability) { return; }
	spawnFromEvent(effect.systems[link.entry.system], event, link.entry.properties, key);
}

function manualEvent(sys: ParticleSystem, particle: int32): ParticleEvent {
	const cap: int32 = sys.stride;
	const position: Vec3 = vec3(
		sys.data[POS_X * cap + particle], sys.data[POS_Y * cap + particle],
		sys.data[POS_Z * cap + particle],
	);
	const velocity: Vec3 = vec3(
		sys.data[VEL_X * cap + particle], sys.data[VEL_Y * cap + particle],
		sys.data[VEL_Z * cap + particle],
	);
	return eventOf(sys, particle, SubEmitterType.Manual, position, velocity, 0.0, 0.0);
}

// ParticleSystem.TriggerSubEmitter: runs every Manual entry `entry` of system `parent` for its
// particle `particle` now, at the particle's position.
export function triggerSubEmitter(
	ref effect: EffectInstance, parent: int32, entry: int32, particle: int32,
): Result<int32, EffectError> {
	let seen: int32 = 0;
	for (let l = 0; l < (effect.links.length as int32); l++) {
		const link: EffectLink = effect.links[l];
		if (link.parent != parent) { continue; }
		if (seen != entry) {
			seen = seen + 1;
			continue;
		}
		if (link.entry.subEmitterType != SubEmitterType.Manual) { break; }
		if (particle < 0 || particle >= effect.systems[parent].count) {
			return Result.err(effectError(EffectErrorKind.NoParticle, parent));
		}
		const event: ParticleEvent = manualEvent(effect.systems[parent], particle);
		emitChild(effect, link, l, event, effect.systems[parent].stepIndex);
		return Result.ok(effect.systems[link.entry.system].count);
	}
	return Result.err(effectError(EffectErrorKind.NotASubEmitter, parent));
}

// ---- the GPU target ----

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	import { GpuLink, gpuLink, gpuLinkGap } from "./gpuEvents";
	import { GpuStep, advanceForGpu, emitWithinGpu, runGpuStep } from "./system";

	let effectLinks: Vec<Vec<GpuLink>> = [];
	let effectLinksFree: Vec<int32> = [];

	function linkGap(entry: SubEmitter, bursts: int32): string { return gpuLinkGap(entry, bursts); }

	function openEffectLinks(links: Vec<EffectLink>, systems: Vec<ParticleSystem>): int32 {
		let made: Vec<GpuLink> = [];
		for (let l = 0; l < (links.length as int32); l++) {
			const link: EffectLink = links[l];
			const child = link.entry.system;
			const curves: CompiledCurves = systems[child].curves;
			const one = gpuLink(
				link.entry, l, link.birth, systems[link.parent].stride, systems[child].capacity, curves,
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

	function closeEffectLinks(at: int32): void {
		if (at < 0) { return; }
		effectLinks[at] = [];
		effectLinksFree.push(at);
	}

	function playEffectOnGpu(ref effect: EffectInstance, world: Mat4): void {
		effect.quiet = 0.0;
		if (effect.gpuLinks < 0) { effect.gpuLinks = openEffectLinks(effect.links, effect.systems); }
		for (let s = 0; s < (effect.systems.length as int32); s++) {
			renewGpuTarget(effect, s);
			effect.systems[s].world = world;
			effect.systems[s].placed = true;
			if (effect.roots[s]) { startPlaying(effect.systems[s], world); }
		}
	}

	// Each system's step hands its events to its children before they step, as dispatch does.
	function stepEffectOnGpu(ref effect: EffectInstance, frame: FrameSteps): void {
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
						step.sim, systems[child].gpuSim, effectLinks[effect.gpuLinks][l], systems[s].stepIndex,
					);
				}
			}
		}
		let playing: boolean = false;
		for (let s = 0; s < (systems.length as int32); s++) { playing = playing || systems[s].playing; }
		effect.quiet = playing ? 0.0 : effect.quiet + frame.h * (frame.count as float64);
		effect.systems = move systems;
	}
} else {
	function linkGap(entry: SubEmitter, bursts: int32): string { return "the GPU target in a build with no compute backend"; }
	function closeEffectLinks(at: int32): void {}
	function playEffectOnGpu(ref effect: EffectInstance, world: Mat4): void {}
	function stepEffectOnGpu(ref effect: EffectInstance, frame: FrameSteps): void {}
}
