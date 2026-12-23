// The velocity a step sets anew and adds to the one a particle keeps: Unity's animated velocity,
// recomputed from zero each step and never integrated.

import { Vec3, vec3 } from "../../math/math3d";
import { NoiseModule } from "../asset";
import {
	DRAW_INHERIT, DRAW_NOISE, DRAW_VELOCITY, NoisePush, noisePush, orbitVelocity,
} from "../simBlocks";
import { BATCH, evaluateBatch, unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import { AxesBatch, axesBatch, readAxes } from "../columnBatch";
import { NOISE_RANGE } from "../noiseFanOut";
import { NoiseRead, noiseBatch } from "../noiseRange";
import { Vec3f, vec3f } from "../../shader/std";
import { MotionBatch, MotionStep, intoSimulation } from "./motionStep";
import { ParticleSystem } from "./state";
import { forBlock, ofBlock } from "./values";

export function flowOverLifetime(
	sys: Borrow<ParticleSystem>, s: Borrow<MotionStep>, ref b: MotionBatch, p: Borrow<AxesBatch>,
	m: int32, ref a: AxesBatch,
): void {
	const c: Borrow<CompiledCurves> = sys.curves;
	for (let k = 0; k < m; k++) {
		const tN: float32 = b.tNs[k];
		const r: float32 = unitDraw(b.seeds[k], DRAW_VELOCITY);
		const linear: Vec3 = vec3(
			c.velocityX.evaluate(tN, r), c.velocityY.evaluate(tN, r), c.velocityZ.evaluate(tN, r),
		);
		let animated: Vec3 = intoSimulation(
			s.spaces, sys.asset.velocityOverLifetime.space, linear,
		);
		const centre: Vec3 = s.origin + vec3(
			c.orbitalOffsetX.evaluate(tN, r), c.orbitalOffsetY.evaluate(tN, r),
			c.orbitalOffsetZ.evaluate(tN, r),
		);
		const orbital: Vec3f = vec3f(
			c.orbitalX.evaluate(tN, r), c.orbitalY.evaluate(tN, r), c.orbitalZ.evaluate(tN, r),
		);
		const pos: Vec3 = vec3(p.x[k], p.y[k], p.z[k]);
		animated = animated + ofBlock(orbitVelocity(
			forBlock(pos - centre), orbital, c.radial.evaluate(tN, r), b.dts[k],
		));
		a.x[k] = animated.x;
		a.y[k] = animated.y;
		a.z[k] = animated.z;
		b.scales[k] = c.speedModifier.evaluate(tN, r);
	}
}

export function inheritCurrent(
	sys: Borrow<ParticleSystem>, b: Borrow<MotionBatch>, m: int32, ref a: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const carried: Vec3 = sys.emitterVelocity.scaled(
			sys.curves.inheritVelocity.evaluate(b.tNs[k], unitDraw(b.seeds[k], DRAW_INHERIT)),
		);
		a.x[k] = a.x[k] + carried.x;
		a.y[k] = a.y[k] + carried.y;
		a.z[k] = a.z[k] + carried.z;
	}
}

// The noise at the start places of the batch at `at`: from the ranges the threads read, or read here
// when one walk is as fast.
export function readNoise(
	ranges: Borrow<Vec<float32>[]>, read: Borrow<NoiseRead>, p: Borrow<AxesBatch>, at: int32,
	m: int32, ref out: AxesBatch,
): void {
	if (ranges.length == 0) {
		noiseBatch(read, p, m, out);
		return;
	}
	const range: Borrow<Vec<float32>> = ranges[at / NOISE_RANGE];
	readAxes(range, (range.length as int32) / 3, 0, at % NOISE_RANGE, m, out);
}

// What the Noise module turns and swells a batch by.
export struct NoiseLooks {
	spins: float32[BATCH];
	swells: float32[BATCH];
}

export function noiseLooks(): NoiseLooks {
	let looks: NoiseLooks = { spins: [0.0], swells: [0.0] };
	for (let k = 0; k < BATCH; k++) { looks.swells[k] = 1.0; }
	return looks;
}

// What the Noise module gives a batch where its field reads `v`, remapped by its curves when they are
// on: the velocity in place of the field, the spin and the factor of the size.
export function noisePushes(
	sys: Borrow<ParticleSystem>, b: Borrow<MotionBatch>, m: int32, ref v: AxesBatch,
	ref looks: NoiseLooks,
): void {
	const n: Borrow<NoiseModule> = sys.asset.noise;
	const c: Borrow<CompiledCurves> = sys.curves;
	let rs: float32[BATCH] = [0.0];
	let places: float32[BATCH] = [0.0];
	let strength: AxesBatch = axesBatch();
	for (let k = 0; k < m; k++) { rs[k] = unitDraw(b.seeds[k], DRAW_NOISE); }
	if (n.remapEnabled) {
		let at: float32[BATCH] = [0.0];
		for (let k = 0; k < m; k++) { at[k] = (v.x[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapX, at, rs, m, v.x);
		for (let k = 0; k < m; k++) { at[k] = (v.y[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapY, at, rs, m, v.y);
		for (let k = 0; k < m; k++) { at[k] = (v.z[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapZ, at, rs, m, v.z);
	}
	evaluateBatch(c.noiseStrengthX, b.tNs, rs, m, strength.x);
	if (n.separateAxes) {
		evaluateBatch(c.noiseStrengthY, b.tNs, rs, m, strength.y);
		evaluateBatch(c.noiseStrengthZ, b.tNs, rs, m, strength.z);
	} else {
		evaluateBatch(c.noiseStrengthX, b.tNs, rs, m, strength.y);
		evaluateBatch(c.noiseStrengthX, b.tNs, rs, m, strength.z);
	}
	evaluateBatch(c.noisePosition, b.tNs, rs, m, places);
	evaluateBatch(c.noiseRotation, b.tNs, rs, m, looks.spins);
	evaluateBatch(c.noiseSize, b.tNs, rs, m, looks.swells);
	// Damping keeps the displacement of the field the same at any frequency (measured 2x the undamped
	// amplitude at frequency 0.5, tests/unity/goldens/noise_*).
	const damp: float32 = n.damping ? 1.0 / n.frequency : 1.0;
	for (let k = 0; k < m; k++) {
		const push: NoisePush = noisePush(
			vec3f(v.x[k], v.y[k], v.z[k]), vec3f(strength.x[k], strength.y[k], strength.z[k]),
			places[k] * damp, looks.spins[k], looks.swells[k],
		);
		v.x[k] = push.velocity.x;
		v.y[k] = push.velocity.y;
		v.z[k] = push.velocity.z;
		looks.spins[k] = push.spin;
		looks.swells[k] = push.size;
	}
}
