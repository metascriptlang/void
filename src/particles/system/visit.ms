// The pass that sees one particle at a time: what it meets, the events it makes, its death and its
// trail.

import { Vec3, vec3 } from "../../math/math3d";
import { CollisionModule, CollisionType, ParticleCollider, SubEmitterType } from "../asset";
import { SimParticle } from "../simBlocks";
import { unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import {
	colliderRows, overlaps, readsDistanceField, sdfRows, sdfSide, surfaceRows, sweep, sweepSdf,
} from "../collision";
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
import { allBits, eventOf, applyTrigger, emitBirth } from "./events";
import { KEPT_X, KEPT_Y, KEPT_Z, KEPT_SCALE, KEPT_LIFE } from "./kept";
import { recordTrail, endTrail } from "./trails";
import { refillSlot } from "./age";

// What a step's particles can meet, the same for every one.
export struct Encounters {
	surfaces: Vec<Vec4f>;
	response: Vec4f;
	sdf: SdfRows;
	// The side of the distance field that is solid, 0 when none is.
	side: float32;
	triggers: Vec<Vec4f>;
	triggerAll: uint32;
}

export function encounters(sys: Borrow<ParticleSystem>): Encounters {
	const collision: Borrow<CollisionModule> = sys.asset.collision;
	const triggered: boolean = sys.asset.trigger.enabled;
	const none: Vec<ParticleCollider> = [];
	return {
		surfaces: !collision.enabled ? [] : surfaceRows(
			collision.planes, collision.collisionType == CollisionType.World ? sys.colliders : none,
			collision.collidesWith,
		),
		response: vec4f(
			collision.minKillSpeed, collision.maxKillSpeed,
			sys.asset.space2D ? 1.0 as float32 : 0.0, 0.0,
		),
		sdf: sdfRows(readsDistanceField(sys.asset), sys.distanceField), side: sdfSide(collision.sdf),
		triggers: triggered ? colliderRows(sys.asset.trigger.colliders) : [],
		triggerAll: triggered ? allBits(sys.asset.trigger.colliders.length as int32) : 0,
	};
}

// A particle between the ends of its step: where it starts, how it goes, and what a collision and its
// triggers leave of it.
struct Mover {
	start: Vec3;
	displacement: Vec3;
	animated: Vec3;
	tN: float32;
	lifetime: float32;
	pending: float32;
	// Seconds of the step it lives, and those scaled by its speed modifier.
	dt: float32;
	reach: float32;
	pos: Vec3;
	vel: Vec3;
	move: Vec3;
	age: float32;
}

function moverAt(sys: Borrow<ParticleSystem>, i: int32, h: float32): Mover {
	const stride: int32 = sys.stride;
	const pending: float32 = get(sys, PENDING, i);
	const dt: float32 = pending >= 0.0 ? pending : h;
	const reach: float32 = sys.kept[KEPT_SCALE * stride + i] * dt;
	const move: Vec3 = vec3(get(sys, MOVE_X, i), get(sys, MOVE_Y, i), get(sys, MOVE_Z, i));
	const start: Vec3 = vec3(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i));
	const displacement: Vec3 = move.scaled(reach);
	return {
		start, displacement,
		animated: vec3(
			sys.kept[KEPT_X * stride + i], sys.kept[KEPT_Y * stride + i],
			sys.kept[KEPT_Z * stride + i],
		),
		tN: sys.kept[KEPT_LIFE * stride + i], lifetime: get(sys, LIFETIME, i), pending, dt, reach,
		pos: start + displacement,
		vel: vec3(get(sys, VEL_X, i), get(sys, VEL_Y, i), get(sys, VEL_Z, i)), move,
		age: get(sys, AGE, i),
	};
}

// Moves each particle and lets it meet what is counted one at a time: surfaces, triggers, the births
// it bears, its death and its trail. Returns the live count.
export function visitParticles(
	ref sys: ParticleSystem, h: float32, aged: int32, met: Borrow<Encounters>,
): int32 {
	let live: int32 = aged;
	let i: int32 = 0;
	while (i < live) {
		let dead: boolean = get(sys, AGE, i) > get(sys, LIFETIME, i);
		if (dead && !sys.wantDeath) {
			live = live - 1;
			bury(sys, i, live, get(sys, AGE, i));
			continue;
		}
		let one: Mover = moverAt(sys, i, h);
		if (sys.asset.collision.enabled && !dead) { collide(sys, i, met, one); }
		if (sys.asset.trigger.enabled && !dead) { dead = triggered(sys, i, met, one); }
		for (let b = 0; b < (sys.births.length as int32); b++) {
			emitBirth(
				sys, i, b, one.start, one.pos, one.vel, one.pending >= 0.0, one.tN, one.dt,
			);
		}
		if (dead) {
			if (sys.wantDeath) {
				sys.events.push(eventOf(
					sys, i, SubEmitterType.Death, one.pos, one.vel, 0.0, 1.0,
				));
			}
			live = live - 1;
			bury(sys, i, live, one.age);
			continue;
		}
		if (sys.asset.modules.length == 0) { recordTrail(sys, i, one.pos, one.age); }
		settle(sys, i, one);
		i = i + 1;
	}
	return live;
}

// Ends particle `i` at `age` and gives its slot to `last`, the last one alive.
function bury(ref sys: ParticleSystem, i: int32, last: int32, age: float32): void {
	endTrail(sys, i, age);
	refillSlot(sys, last, i);
}

function collide(
	ref sys: ParticleSystem, i: int32, met: Borrow<Encounters>, ref one: Mover,
): void {
	const path: SweepPath = {
		start: forBlock(one.start), displacement: forBlock(one.displacement),
		radius: get(sys, SIZE_X, i) * 0.5 * sys.asset.collision.radiusScale,
	};
	let hit: Contact = sweep(path, met.surfaces);
	if (met.side != 0.0) {
		hit = nearer(hit, sweepSdf(path, sys.distanceField.texture, met.sdf, met.side));
	}
	if (hit.surface == SURFACE_NONE) { return; }
	const c: Borrow<CompiledCurves> = sys.curves;
	const r: float32 = unitDraw(sys.seeds[i], DRAW_COLLISION);
	const values: Vec3f = vec3f(
		c.collisionBounce.evaluate(one.tN, r), c.collisionDampen.evaluate(one.tN, r),
		c.collisionLifetimeLoss.evaluate(one.tN, r),
	);
	const before: SimParticle = {
		position: forBlock(one.pos), velocity: forBlock(one.vel), move: forBlock(one.move),
		age: one.age, lifetime: one.lifetime, pending: one.pending,
	};
	const after: SimParticle = collided(
		before, forBlock(one.animated), path, hit, one.reach, values, met.response,
	);
	one.pos = ofBlock(after.position);
	one.vel = ofBlock(after.velocity);
	one.move = ofBlock(after.move);
	one.age = after.age;
	if (!sys.wantCollision || !hit.meets) { return; }
	sys.events.push({
		...eventOf(
			sys, i, SubEmitterType.Collision, ofBlock(contactPoint(path, hit)), one.vel,
			one.dt * (1.0 - hit.fraction), saturate(one.age / one.lifetime),
		),
		normal: ofBlock(hit.normal), collider: hit.surface,
	});
}

// Answers whether a trigger killed it.
function triggered(
	ref sys: ParticleSystem, i: int32, met: Borrow<Encounters>, one: Borrow<Mover>,
): boolean {
	const radius: float32 = get(sys, SIZE_X, i) * 0.5 * sys.asset.trigger.radiusScale;
	const now: uint32 = overlaps(forBlock(one.pos), radius, met.triggers);
	const bits: TriggerBits = triggerBits(now, sys.inside[i], met.triggerAll);
	sys.inside[i] = now;
	// A particle born inside a collider enters it (tests/unity/goldens/trigger_enter_kill).
	const enters: boolean = applyTrigger(
		sys, i, sys.asset.trigger.enter, TriggerEvent.Enter, bits.enter, one.pos, one.vel,
	);
	const exits: boolean = applyTrigger(
		sys, i, sys.asset.trigger.exit, TriggerEvent.Exit, bits.exit, one.pos, one.vel,
	);
	const stays: boolean = applyTrigger(
		sys, i, sys.asset.trigger.inside, TriggerEvent.Inside, bits.inside, one.pos, one.vel,
	);
	const lacks: boolean = applyTrigger(
		sys, i, sys.asset.trigger.outside, TriggerEvent.Outside, bits.outside, one.pos, one.vel,
	);
	return enters || exits || stays || lacks;
}

function settle(ref sys: ParticleSystem, i: int32, one: Borrow<Mover>): void {
	put(sys, POS_X, i, one.pos.x);
	put(sys, POS_Y, i, one.pos.y);
	put(sys, POS_Z, i, one.pos.z);
	put(sys, VEL_X, i, one.vel.x);
	put(sys, VEL_Y, i, one.vel.y);
	put(sys, VEL_Z, i, one.vel.z);
	put(sys, MOVE_X, i, one.move.x);
	put(sys, MOVE_Y, i, one.move.y);
	put(sys, MOVE_Z, i, one.move.z);
	put(sys, AGE, i, one.age);
}
