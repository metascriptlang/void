import { Vec3, vec3 } from "../../math/math3d";
import { SubEmitterType, TriggerAction } from "../asset";
import { DRAW_BIRTH } from "../simBlocks";
import { unitDraw } from "../curve";
import {
	SIZE_X, SIZE_Y, SIZE_Z, ROT_X, ROT_Y, ROT_Z, COLOR_R, COLOR_G, COLOR_B, COLOR_A, BIRTH_CARRY,
} from "../columns";
import { TriggerEvent, ParticleEvent, ParticleSystem, put, get } from "./state";

// The event a particle makes, carrying the state its children may inherit.
export function eventOf(
	sys: ParticleSystem, i: int32, kind: SubEmitterType, position: Vec3, velocity: Vec3, before: float32,
	ageFraction: float32,
): ParticleEvent {
	return {
		kind: kind, trigger: TriggerEvent.Inside, link: -1, count: -1,
		position: position, from: position, velocity: velocity, normal: vec3(0.0, 1.0, 0.0), collider: -1,
		color: { r: get(sys, COLOR_R, i), g: get(sys, COLOR_G, i), b: get(sys, COLOR_B, i), a: get(sys, COLOR_A, i) },
		size: vec3(get(sys, SIZE_X, i), get(sys, SIZE_Y, i), get(sys, SIZE_Z, i)),
		rotation: vec3(get(sys, ROT_X, i), get(sys, ROT_Y, i), get(sys, ROT_Z, i)),
		ageFraction: ageFraction, before: before, seed: sys.seeds[i],
	};
}

export function allBits(n: int32): uint32 {
	return n >= 32 ? 0xFFFFFFFF : ((1 as uint32) << (n as uint32)) - 1;
}

// One trigger event type for the colliders in `bits`: Kill reports death, Callback records an
// event for the app and the Trigger sub-emitters.
export function applyTrigger(
	ref sys: ParticleSystem, i: int32, action: TriggerAction, kind: TriggerEvent, bits: uint32, pos: Vec3,
	vel: Vec3,
): boolean {
	if (bits == 0) { return false; }
	return match (action) {
		TriggerAction.Ignore => false,
		TriggerAction.Kill => true,
		TriggerAction.Callback => {
			let collider: int32 = 0;
			while (((bits >> (collider as uint32)) & 1) == 0) { collider = collider + 1; }
			sys.events.push({
				...eventOf(sys, i, SubEmitterType.Trigger, pos, vel, 0.0, 0.0),
				trigger: kind, collider: collider,
			});
			return false;
		},
	};
}

// A Birth link's children for one parent particle this step: the child's bursts when the parent
// is born, then its rate over time and distance carried per parent (Unity's m_EmitAccumulator).
export function emitBirth(
	ref sys: ParticleSystem, i: int32, b: int32, from: Vec3, to: Vec3, vel: Vec3, born: boolean, tN: float32,
	dt: float32,
): void {
	if (born) {
		sys.events.push({ ...eventOf(sys, i, SubEmitterType.Birth, from, vel, dt, tN), link: b });
	}
	const r: float32 = unitDraw(sys.seeds[i], DRAW_BIRTH);
	const carry: float32 = get(sys, BIRTH_CARRY + b, i)
		+ sys.births[b].rate.evaluate(tN, r) * dt + sys.births[b].distanceRate.evaluate(tN, r) * (to - from).length();
	const n: int32 = Math.floor(carry as float64) as int32;
	put(sys, BIRTH_CARRY + b, i, carry - (n as float32));
	if (n > 0) {
		sys.events.push({ ...eventOf(sys, i, SubEmitterType.Birth, to, vel, dt, tN), link: b, count: n, from: from });
	}
}
