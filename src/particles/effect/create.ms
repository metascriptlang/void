import {
	ParticleEffect, ParticleSystemAsset, SimTarget, SubEmitter, SubEmitterType,
} from "../asset";
import { CompiledMinMaxCurve, CurveMode } from "../curve";
import { CompiledCurves } from "../compiled";
import { ParticleSystem, MAX_BIRTH_LINKS, mix } from "../system";
import { EffectErrorKind, EffectError, effectError, EffectLink, EffectInstance } from "./instance";
import { effectTarget } from "./target";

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
	parent: ParticleSystemAsset, child: ParticleSystemAsset, entry: SubEmitter,
	curves: CompiledCurves,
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
