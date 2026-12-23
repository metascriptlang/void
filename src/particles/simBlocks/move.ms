import { NoiseDrift, turbulenceDirection } from "../noise";
import { lengthSquared, scaled } from "../shapeBlock";
import { Vec3f, Vec4f, sqrt, vec3f } from "../../shader/std";
import { SimParams } from "./step";
import { SimParticle, particleStep } from "./particle";
import { intoSimulation, outOfSimulation, dragged, limited } from "./velocity";

// What a particle's modules give its move, evaluated at its age.
export struct MoveValues {
	// The share of the scene's gravity the particle feels.
	gravity: float32;
	// turbulence.influence in [0, 1].
	influence: float32;
	force: Vec3f;
	// velocityOverLifetime's velocity, set anew each step and never kept, and its speedModifier.
	animated: Vec3f;
	speedScale: float32;
	drag: float32;
	dragBySpeed: float32;
	// limited's cap, its w -1 when the module is off and 2 for a cap per axis of the other space.
	cap: Vec4f;
	dampen: float32;
}

function steered(v: Vec3f, toward: Vec3f, influence: float32): Vec3f {
	const k: float32 = sqrt(lengthSquared(v)) * (1.0 + (1.0 - influence) * 0.2);
	return vec3f(
		v.x + (toward.x * k - v.x) * influence, v.y + (toward.y * k - v.y) * influence,
		v.z + (toward.z * k - v.z) * influence,
	);
}

// `v` after the particle's own force, then the share of gravity it feels: the first of the move,
// which a step with fields (interactBlock.ms) splits to put them between and after the two.
export function forced(v: Vec3f, m: MoveValues, dt: float32): Vec3f {
	return v + scaled(m.force, dt);
}

export function fallen(v: Vec3f, s: SimParams, m: MoveValues, dt: float32): Vec3f {
	const fall: float32 = m.gravity * dt;
	return vec3f(v.x + s.gravity.x * fall, v.y + s.gravity.y * fall, v.z + s.gravity.z * fall);
}

// The move over the particle's step, in T0's order: force, gravity, drag, Godot's turbulence
// (particle_process_material.cpp:1039-1062 @f62fdbde), the limit.
export function moveParticle(p: SimParticle, s: SimParams, m: MoveValues): SimParticle {
	const dt: float32 = particleStep(p, s);
	return settled(p, s, m, fallen(forced(p.velocity, m, dt), s, m, dt), dt);
}

// The rest of the move, from the velocity `pushed` its forces left.
export function settled(
	p: SimParticle, s: SimParams, m: MoveValues, pushed: Vec3f, dt: float32,
): SimParticle {
	let v: Vec3f = pushed;
	if (m.drag > 0.0) { v = dragged(v, m.drag, m.dragBySpeed, dt); }
	let animated: Vec3f = m.animated;
	if (m.influence > 0.0) {
		const drift: NoiseDrift = { cell: s.driftCell, fraction: s.driftFraction };
		const toward: Vec3f = turbulenceDirection(
			p.position, s.turbulence.x, s.turbulence.y, drift,
		);
		v = steered(v, toward, m.influence);
		animated = steered(animated, toward, m.influence);
	}
	if (m.cap.w >= 0.0) {
		let along: Vec3f = v;
		let beside: Vec3f = animated;
		let cap: Vec4f = m.cap;
		if (cap.w == 2.0) {
			along = outOfSimulation(s, v);
			beside = outOfSimulation(s, animated);
			cap.w = 1.0;
		}
		v = limited(along, beside, cap, m.dampen, dt);
		if (m.cap.w == 2.0) { v = intoSimulation(s, v, 1.0); }
	}
	const move: Vec3f = v + animated;
	return {
		position: p.position + scaled(move, m.speedScale * dt),
		velocity: v,
		move,
		age: p.age,
		lifetime: p.lifetime,
		pending: -1.0,
	};
}
