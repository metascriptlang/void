// What changes the velocity a particle keeps, a batch at a time. A step is inlined where the batch
// is cut, which proves its indices; alone it would check each one.

import { Vec3, vec3 } from "../../math/math3d";
import { LimitVelocityOverLifetimeModule } from "../asset";
import {
	DRAW_FORCE, DRAW_GRAVITY, DRAW_LIMIT, DRAW_TURBULENCE, dragBySize, dragged, limited,
} from "../simBlocks";
import { unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import { AxesBatch } from "../columnBatch";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import { sampleVolume, sdfTexels } from "../collision";
import {
	DRAW_LINEAR_ACCELERATION, DRAW_RADIAL_ACCELERATION, DRAW_TANGENTIAL_ACCELERATION, accelerations,
	conformToSdf, conformToSphere, forceDraw, throughForceField, throughVectorField,
	vectorFieldPoint,
} from "../fieldBlock";
import { MotionBatch, MotionStep, intoSimulation, outOfSimulation } from "./motionStep";
import { ParticleSystem } from "./state";
import { forBlock, ofBlock, saturate } from "./values";

@inline export function forceOverLifetime(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, b: Borrow<MotionBatch>, m: int32,
	ref v: AxesBatch,
): void {
	const c: Borrow<CompiledCurves> = sys.curves;
	for (let k = 0; k < m; k++) {
		const r: float32 = forceDraw(
			b.seeds[k], sys.stepIndex, sys.asset.forceOverLifetime.randomized, DRAW_FORCE,
		);
		const f: Vec3 = vec3(
			c.forceX.evaluate(b.tNs[k], r), c.forceY.evaluate(b.tNs[k], r),
			c.forceZ.evaluate(b.tNs[k], r),
		);
		const pushed: Vec3 = intoSimulation(s.spaces, sys.asset.forceOverLifetime.space, f)
			.scaled(b.dts[k]);
		v.x[k] = v.x[k] + pushed.x;
		v.y[k] = v.y[k] + pushed.y;
		v.z[k] = v.z[k] + pushed.z;
	}
}

@inline export function drawFalls(
	sys: Borrow<ParticleSystem>, emitterN: float32, ref b: MotionBatch, m: int32,
): void {
	for (let k = 0; k < m; k++) {
		b.falls[k] = sys.curves.gravityModifier.evaluate(
			emitterN, unitDraw(b.seeds[k], DRAW_GRAVITY),
		);
	}
}

@inline export function accelerate(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, b: Borrow<MotionBatch>,
	p: Borrow<AxesBatch>, m: int32, ref v: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const gained: Vec3 = accelerationAt(
			sys, b.seeds[k], b.tNs[k], vec3(v.x[k], v.y[k], v.z[k]),
			vec3(p.x[k], p.y[k], p.z[k]) - s.origin, s.gravity.scaled(b.falls[k]),
		).scaled(b.dts[k]);
		v.x[k] = v.x[k] + gained.x;
		v.y[k] = v.y[k] + gained.y;
		v.z[k] = v.z[k] + gained.z;
	}
}

// Godot's linear, radial and tangential accelerations of a particle `diff` from the emitter's
// origin, read from the velocity before this step's gravity (cpp:965-985).
function accelerationAt(
	sys: Borrow<ParticleSystem>, seed: uint32, tN: float32, vel: Vec3, diff: Vec3, gravity: Vec3,
): Vec3 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const values: Vec3f = vec3f(
		c.linearAcceleration.evaluate(tN, unitDraw(seed, DRAW_LINEAR_ACCELERATION)),
		c.radialAcceleration.evaluate(tN, unitDraw(seed, DRAW_RADIAL_ACCELERATION)),
		c.tangentialAcceleration.evaluate(tN, unitDraw(seed, DRAW_TANGENTIAL_ACCELERATION)),
	);
	return ofBlock(accelerations(
		forBlock(vel), forBlock(diff), forBlock(gravity), values, sys.asset.space2D,
	));
}

@inline export function throughForceFields(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, b: Borrow<MotionBatch>,
	p: Borrow<AxesBatch>, m: int32, ref v: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const multiplier: float32 = sys.curves.externalMultiplier.evaluate(
			b.tNs[k], unitDraw(b.seeds[k], DRAW_GRAVITY),
		);
		let through: Vec3f = vec3f(v.x[k], v.y[k], v.z[k]);
		for (const field of s.forces) {
			through = throughForceField(
				through, vec3f(p.x[k], p.y[k], p.z[k]), b.sizes[k], field, multiplier, b.dts[k],
			);
		}
		v.x[k] = through.x;
		v.y[k] = through.y;
		v.z[k] = through.z;
	}
}

@inline export function followVectorField(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, b: Borrow<MotionBatch>,
	p: Borrow<AxesBatch>, m: int32, ref v: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const inside: Vec4f = vectorFieldPoint(vec3f(p.x[k], p.y[k], p.z[k]), s.flow);
		if (!(inside.w > 0.0)) { continue; }
		const drawn: Vec3f = throughVectorField(
			vec3f(v.x[k], v.y[k], v.z[k]),
			sampleVolume(sys.vectorField.texture, inside.xyz, true).xyz, s.flow, b.dts[k],
		);
		v.x[k] = drawn.x;
		v.y[k] = drawn.y;
		v.z[k] = drawn.z;
	}
}

@inline export function drawToSphere(
	s: Borrow<MotionStep>, b: Borrow<MotionBatch>, p: Borrow<AxesBatch>, m: int32, ref v: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const drawn: Vec3f = conformToSphere(
			vec3f(v.x[k], v.y[k], v.z[k]), vec3f(p.x[k], p.y[k], p.z[k]), s.sphere, s.toSphere,
			b.dts[k],
		);
		v.x[k] = drawn.x;
		v.y[k] = drawn.y;
		v.z[k] = drawn.z;
	}
}

@inline export function drawToSdf(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, b: Borrow<MotionBatch>,
	p: Borrow<AxesBatch>, m: int32, ref v: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const place: Vec3f = vec3f(p.x[k], p.y[k], p.z[k]);
		const drawn: Vec3f = conformToSdf(
			vec3f(v.x[k], v.y[k], v.z[k]), place,
			sdfTexels(place, sys.distanceField.texture, s.sdf), s.sdf, s.toSdf, b.dts[k],
		);
		v.x[k] = drawn.x;
		v.y[k] = drawn.y;
		v.z[k] = drawn.z;
	}
}

@inline export function drag(
	sys: Borrow<ParticleSystem>, b: Borrow<MotionBatch>, m: int32, ref v: AxesBatch,
): void {
	const limit: Borrow<LimitVelocityOverLifetimeModule> = sys.asset.limitVelocityOverLifetime;
	for (let k = 0; k < m; k++) {
		let slows: float32 = sys.curves.drag.evaluate(b.tNs[k], unitDraw(b.seeds[k], DRAW_LIMIT));
		if (limit.multiplyDragByParticleSize) { slows = dragBySize(slows, b.sizes[k]); }
		const slowed: Vec3f = dragged(
			vec3f(v.x[k], v.y[k], v.z[k]), slows, limit.multiplyDragByParticleVelocity ? 1.0 : 0.0,
			b.dts[k],
		);
		v.x[k] = slowed.x;
		v.y[k] = slowed.y;
		v.z[k] = slowed.z;
	}
}

// Godot's turbulence: the velocities turned toward the directions `toward` by its influence.
@inline export function steer(
	sys: Borrow<ParticleSystem>, b: Borrow<MotionBatch>, toward: Borrow<AxesBatch>, m: int32,
	ref v: AxesBatch, ref a: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const share: float32 = saturate(sys.curves.turbulenceInfluence.evaluate(
			b.tNs[k], unitDraw(b.seeds[k], DRAW_TURBULENCE),
		));
		const way: Vec3 = vec3(toward.x[k], toward.y[k], toward.z[k]);
		const vel: Vec3 = steered(vec3(v.x[k], v.y[k], v.z[k]), way, share);
		const animated: Vec3 = steered(vec3(a.x[k], a.y[k], a.z[k]), way, share);
		v.x[k] = vel.x;
		v.y[k] = vel.y;
		v.z[k] = vel.z;
		a.x[k] = animated.x;
		a.y[k] = animated.y;
		a.z[k] = animated.z;
	}
}

// Godot's turbulence mix: `v` turned toward the unit `toward` by `k`, its speed kept and raised by
// up to a fifth as `k` falls (cpp:1050-1052).
function steered(v: Vec3, toward: Vec3, k: float32): Vec3 {
	const speed: float32 = v.length() * (1.0 + (1.0 - k) * 0.2);
	return v.scaled(1.0 - k) + toward.scaled(speed * k);
}

@inline export function limitVelocity(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, b: Borrow<MotionBatch>,
	a: Borrow<AxesBatch>, m: int32, ref v: AxesBatch,
): void {
	const limit: Borrow<LimitVelocityOverLifetimeModule> = sys.asset.limitVelocityOverLifetime;
	const c: Borrow<CompiledCurves> = sys.curves;
	for (let k = 0; k < m; k++) {
		const r: float32 = unitDraw(b.seeds[k], DRAW_LIMIT);
		const vel: Vec3 = vec3(v.x[k], v.y[k], v.z[k]);
		const animated: Vec3 = vec3(a.x[k], a.y[k], a.z[k]);
		let held: Vec3 = vel;
		if (limit.separateAxes) {
			const cap: Vec4f = vec4f(
				c.limitX.evaluate(b.tNs[k], r), c.limitY.evaluate(b.tNs[k], r),
				c.limitZ.evaluate(b.tNs[k], r), 1.0,
			);
			held = intoSimulation(s.spaces, limit.space, ofBlock(limited(
				forBlock(outOfSimulation(s.spaces, limit.space, vel)),
				forBlock(outOfSimulation(s.spaces, limit.space, animated)), cap, limit.dampen,
				b.dts[k],
			)));
		} else {
			const cap: Vec4f = vec4f(c.limit.evaluate(b.tNs[k], r), 0.0, 0.0, 0.0);
			held = ofBlock(limited(forBlock(vel), forBlock(animated), cap, limit.dampen, b.dts[k]));
		}
		v.x[k] = held.x;
		v.y[k] = held.y;
		v.z[k] = held.z;
	}
}
