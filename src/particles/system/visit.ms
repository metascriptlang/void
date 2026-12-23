import { Vec3, vec3 } from "../../math/math3d";
import { SubEmitterType } from "../asset";
import { SimParticle } from "../simBlocks";
import { unitDraw } from "../curve";
import { Vec3f, Vec4f, vec3f } from "../../shader/std";
import { overlaps, sweep, sweepSdf } from "../collision";
import {
	Contact, DRAW_COLLISION, SURFACE_NONE, SweepPath, TriggerBits, collided, contactPoint, nearer,
	triggerBits,
} from "../collisionBlock";
import { SdfRows } from "../fieldBlock";
import {
	POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME, SIZE_X,
	PENDING,
} from "../columns";
import { TriggerEvent, ParticleSystem, put, get } from "./state";
import { saturate, forBlock, ofBlock } from "./values";
import { eventOf, applyTrigger, emitBirth } from "./events";
import { KEPT_X, KEPT_Y, KEPT_Z, KEPT_SCALE, KEPT_LIFE } from "./batch";
import { recordTrail, endTrail } from "./trails";
import { moveSlot } from "./age";

// Moves each particle and lets it meet what is counted one at a time: surfaces, triggers, the births
// it bears, its death and its trail. Returns the live count.
export function visitParticles(
	ref sys: ParticleSystem, h: float32, aged: int32, surfaces: Vec<Vec4f>, response: Vec4f, sdf: SdfRows, side: float32,
	triggers: Vec<Vec4f>, triggerAll: uint32,
): int32 {
	const collides: boolean = sys.asset.collision.enabled;
	const triggered: boolean = sys.asset.trigger.enabled;
	const stride: int32 = sys.stride;
	let live: int32 = aged;
	let i: int32 = 0;
	while (i < live) {
		const seed: uint32 = sys.seeds[i];
		const lifetime: float32 = get(sys, LIFETIME, i);
		const pending: float32 = get(sys, PENDING, i);
		const dt: float32 = pending >= 0.0 ? pending : h;
		let age: float32 = get(sys, AGE, i);
		let dead: boolean = age > lifetime;
		if (dead && !sys.wantDeath) {
			endTrail(sys, i, age);
			live = live - 1;
			moveSlot(sys, live, i);
			continue;
		}
		const tN: float32 = sys.kept[KEPT_LIFE * stride + i];
		const speedScale: float32 = sys.kept[KEPT_SCALE * stride + i];
		const animated: Vec3 = vec3(sys.kept[KEPT_X * stride + i], sys.kept[KEPT_Y * stride + i], sys.kept[KEPT_Z * stride + i]);
		let vel: Vec3 = vec3(get(sys, VEL_X, i), get(sys, VEL_Y, i), get(sys, VEL_Z, i));
		let move: Vec3 = vec3(get(sys, MOVE_X, i), get(sys, MOVE_Y, i), get(sys, MOVE_Z, i));
		const start: Vec3 = vec3(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i));
		const displacement: Vec3 = move.scaled(speedScale * dt);
		let pos: Vec3 = start + displacement;
		if (collides && !dead) {
			const path: SweepPath = {
				start: forBlock(start), displacement: forBlock(displacement),
				radius: get(sys, SIZE_X, i) * 0.5 * sys.asset.collision.radiusScale,
			};
			let hit: Contact = sweep(path, surfaces);
			if (side != 0.0) { hit = nearer(hit, sweepSdf(path, sys.distanceField.texture, sdf, side)); }
			if (hit.surface != SURFACE_NONE) {
				const r: float32 = unitDraw(seed, DRAW_COLLISION);
				const values: Vec3f = vec3f(
					sys.curves.collisionBounce.evaluate(tN, r), sys.curves.collisionDampen.evaluate(tN, r),
					sys.curves.collisionLifetimeLoss.evaluate(tN, r),
				);
				const before: SimParticle = {
					position: forBlock(pos), velocity: forBlock(vel), move: forBlock(move), age, lifetime, pending,
				};
				const after: SimParticle = collided(before, forBlock(animated), path, hit, speedScale * dt, values, response);
				pos = ofBlock(after.position);
				vel = ofBlock(after.velocity);
				move = ofBlock(after.move);
				age = after.age;
				if (sys.wantCollision && hit.meets) {
					const contact: Vec3 = ofBlock(contactPoint(path, hit));
					sys.events.push({
						...eventOf(sys, i, SubEmitterType.Collision, contact, vel, dt * (1.0 - hit.fraction), saturate(age / lifetime)),
						normal: ofBlock(hit.normal), collider: hit.surface,
					});
				}
			}
		}
		if (triggered && !dead) {
			const radius: float32 = get(sys, SIZE_X, i) * 0.5 * sys.asset.trigger.radiusScale;
			const now: uint32 = overlaps(forBlock(pos), radius, triggers);
			const bits: TriggerBits = triggerBits(now, sys.inside[i], triggerAll);
			sys.inside[i] = now;
			// A particle born inside a collider enters it (tests/unity/goldens/trigger_enter_kill).
			dead = applyTrigger(sys, i, sys.asset.trigger.enter, TriggerEvent.Enter, bits.enter, pos, vel) || dead;
			dead = applyTrigger(sys, i, sys.asset.trigger.exit, TriggerEvent.Exit, bits.exit, pos, vel) || dead;
			dead = applyTrigger(sys, i, sys.asset.trigger.inside, TriggerEvent.Inside, bits.inside, pos, vel) || dead;
			dead = applyTrigger(sys, i, sys.asset.trigger.outside, TriggerEvent.Outside, bits.outside, pos, vel) || dead;
		}
		for (let b = 0; b < (sys.births.length as int32); b++) {
			emitBirth(sys, i, b, start, pos, vel, pending >= 0.0, tN, dt);
		}
		if (dead) {
			if (sys.wantDeath) {
				sys.events.push(eventOf(sys, i, SubEmitterType.Death, pos, vel, 0.0, 1.0));
			}
			endTrail(sys, i, age);
			live = live - 1;
			moveSlot(sys, live, i);
			continue;
		}
		if (sys.asset.modules.length == 0) { recordTrail(sys, i, pos, age); }
		put(sys, POS_X, i, pos.x);
		put(sys, POS_Y, i, pos.y);
		put(sys, POS_Z, i, pos.z);
		put(sys, VEL_X, i, vel.x);
		put(sys, VEL_Y, i, vel.y);
		put(sys, VEL_Z, i, vel.z);
		put(sys, MOVE_X, i, move.x);
		put(sys, MOVE_Y, i, move.y);
		put(sys, MOVE_Z, i, move.z);
		put(sys, AGE, i, age);
		i = i + 1;
	}
	return live;
}
