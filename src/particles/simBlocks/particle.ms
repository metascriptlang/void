import { ShapeRows, ShapeSpot, scaled, shapeSpot } from "../shapeBlock";
import { EmitterRows, SpawnInstant, SpawnRun } from "../spawnRun";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import { SimParams } from "./step";

export struct SimParticle {
	position: Vec3f;
	velocity: Vec3f;
	// T0's MOVE columns: the velocity plus velocityOverLifetime's, before speedModifier.
	move: Vec3f;
	age: float32;
	lifetime: float32;
	// Seconds between its birth and the end of the step it was born in, -1 once it has stepped.
	pending: float32;
}

// startLifetime, startSpeed, startSize, startRotation and startColor of one particle, drawn at its
// cycle time.
export struct StartValues {
	lifetime: float32;
	speed: float32;
	size: Vec3f;
	rotation: Vec3f;
	color: Vec4f;
	// The emitter's arc and radius speeds at that time.
	arcSpeed: float32;
	radiusSpeed: float32;
	// The share of the emitter's velocity it is born with.
	inherit: float32;
}

export function inheriting(p: SimParticle, velocity: Vec3f, share: float32): SimParticle {
	return {
		position: p.position, velocity: p.velocity + scaled(velocity, share), move: p.move,
		age: p.age, lifetime: p.lifetime,
		pending: p.pending,
	};
}

// Particle `k` of `run`, born at `born` with `start`: placed and headed by the shape through the
// emitter's matrix, where the emitter was at that instant (T0's spawnAt).
export function initParticle(
	e: EmitterRows, shape: ShapeRows, run: SpawnRun, born: SpawnInstant, start: StartValues,
	seed: uint32, k: float32,
): SimParticle {
	return emitted(e, shapeSpot(shape, seed, spawnPlace(e, run, born, k)), born, start);
}

// What shapeSpot reads of the run's k-th spawn beside its seed.
export function spawnPlace(e: EmitterRows, run: SpawnRun, born: SpawnInstant, k: float32): Vec4f {
	return vec4f(
		run.place.x + k, run.place.y, e.timers.x - e.timers.y * born.age,
		e.timers.z - e.timers.w * born.age,
	);
}

// The newborn `spot` makes, moved by the emitter as it stood at the birth.
export function emitted(
	e: EmitterRows, spot: ShapeSpot, born: SpawnInstant, start: StartValues,
): SimParticle {
	const p: Vec3f = spot.position;
	const v: Vec3f = vec3f(
		spot.direction.x * start.speed, spot.direction.y * start.speed,
		spot.direction.z * start.speed,
	);
	return {
		position: vec3f(
			p.x * e.toX.x + p.y * e.toX.y + p.z * e.toX.z + (e.toX.w - e.velocity.x * born.age),
			p.x * e.toY.x + p.y * e.toY.y + p.z * e.toY.z + (e.toY.w - e.velocity.y * born.age),
			p.x * e.toZ.x + p.y * e.toZ.y + p.z * e.toZ.z + (e.toZ.w - e.velocity.z * born.age),
		),
		velocity: vec3f(
			v.x * e.toX.x + v.y * e.toX.y + v.z * e.toX.z,
			v.x * e.toY.x + v.y * e.toY.y + v.z * e.toY.z,
			v.x * e.toZ.x + v.y * e.toZ.y + v.z * e.toZ.z,
		),
		move: vec3f(0.0, 0.0, 0.0),
		age: 0.0,
		lifetime: start.lifetime,
		pending: born.age,
	};
}

// The seconds the particle simulates this step: from its birth in the step it is born in.
export function particleStep(p: SimParticle, s: SimParams): float32 {
	return p.pending >= 0.0 ? p.pending : s.gravity.w;
}

// Ages the particle by its step; one older than its lifetime is dead and nothing else moves.
export function ageParticle(p: SimParticle, s: SimParams): SimParticle {
	return {
		position: p.position, velocity: p.velocity, move: p.move, age: p.age + particleStep(p, s),
		lifetime: p.lifetime,
		pending: p.pending,
	};
}

export function isDead(p: SimParticle): boolean {
	return p.age > p.lifetime;
}
