import { Vec3, vec3 } from "../../math/math3d";
import { SubEmitterType } from "../asset";
import { unitDraw } from "../curve";
import {
	ParticleSystem, ParticleEvent, DRAW_SUB_EMITTER, spawnFromEvent, eventOf, mix, POS_X, POS_Y,
	POS_Z, VEL_X, VEL_Y, VEL_Z,
} from "../system";
import { EffectErrorKind, EffectError, effectError, EffectLink, EffectInstance } from "./instance";

// Hands system `s`'s new events to the sub-emitters that consume them.
export function dispatch(ref effect: EffectInstance, s: int32): void {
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

function emitChild(
	ref effect: EffectInstance, link: EffectLink, l: int32, event: ParticleEvent, stepIndex: uint32,
): void {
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
