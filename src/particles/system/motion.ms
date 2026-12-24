// One step of a system the CPU runs: every particle aged, its modules run a batch at a time, then
// the passes that see one particle at a time and those that write its looks.

import { Vec3 } from "../../math/math3d";
import { InheritVelocityMode } from "../asset";
import { BATCH, CompiledMinMaxCurve, CurveMode } from "../curve";
import {
	AxesBatch, addBatch, batchSize, readAxes, readColumn, writeAxes, writeColumn,
} from "../columnBatch";
import { noiseRanges } from "../noiseFanOut";
import { AGE, LIFETIME, MOVE_X, PENDING, POS_X, SIZE_X, VEL_X } from "../columns";
import { ParticleSystem } from "./state";
import { saturate } from "./values";
import { requireVolumes } from "./placed";
import { MotionBatch, MotionStep, motionStep } from "./motionStep";
import {
	NoiseLooks, flowOverLifetime, inheritCurrent, noisePushes, readNoise,
} from "./animated";
import {
	accelerate, drag, drawFalls, drawToSdf, drawToSphere, followVectorField, forceOverLifetime,
	limitVelocity, steer, throughForceFields,
} from "./forces";
import {
	KEPT_COLUMNS, KEPT_LIFE, KEPT_SCALE, KEPT_SIZE, KEPT_SPIN, KEPT_X,
} from "./kept";
import { ageParticles } from "./age";
import { Encounters, encounters, visitParticles } from "./visit";
import { writeLooks } from "./looks";

function varies(c: Borrow<CompiledMinMaxCurve>): boolean {
	return c.mode == CurveMode.TwoConstants || c.mode == CurveMode.TwoCurves;
}

export function updateParticles(ref sys: ParticleSystem, h: float32): void {
	requireVolumes(sys.asset, sys.vectorField, sys.distanceField);
	const s: MotionStep = motionStep(sys, h);
	const met: Encounters = encounters(sys);
	const aged: int32 = ageParticles(sys, h);
	// Collisions, triggers, events and trails see one particle at a time, in the order removal
	// leaves them.
	const visits: boolean = sys.asset.collision.enabled || sys.asset.trigger.enabled ||
		sys.wantDeath || sys.births.length > 0 ||
		sys.trails.perSlot > 0 && sys.asset.modules.length == 0;
	moveBatches(sys, s, aged, visits);
	sys.count = visits ? visitParticles(sys, h, aged, met) : aged;
	writeLooks(sys, h);
}

// Runs the modules over `aged` particles and moves them, unless the visit that follows does.
function moveBatches(
	ref sys: ParticleSystem, s: Borrow<MotionStep>, aged: int32, visits: boolean,
): void {
	const stride: int32 = sys.stride;
	const noises: boolean = sys.asset.noise.enabled;
	const steers: boolean = sys.asset.turbulence.enabled;
	const limits: boolean = sys.asset.limitVelocityOverLifetime.enabled;
	const inherits: boolean = sys.asset.inheritVelocity.enabled && !s.spaces.local
		&& sys.asset.inheritVelocity.mode == InheritVelocityMode.Current;
	const drawsGravity: boolean = varies(sys.curves.gravityModifier);
	const steady: float32 = sys.curves.gravityModifier.evaluate(s.emitterN, 0.0);
	const keeps: boolean = visits || noises;
	if (keeps && sys.kept.length == 0) { sys.kept = new Array(KEPT_COLUMNS * stride); }
	const none: Vec<float32>[] = [];
	const fields: Vec<float32>[] = noises ? noiseRanges(sys.data, stride, aged, s.field) : none;
	const directions: Vec<float32>[] = steers
		? noiseRanges(sys.data, stride, aged, s.turbulence) : none;
	let b: MotionBatch = {
		seeds: [0], dts: [0.0], tNs: [0.0], lifetimes: [0.0], sizes: [0.0], falls: [0.0],
		scales: [0.0],
	};
	let p: AxesBatch = { x: [0.0], y: [0.0], z: [0.0] };
	let v: AxesBatch = { x: [0.0], y: [0.0], z: [0.0] };
	// The velocity set anew each step, never integrated into `v`.
	let a: AxesBatch = { x: [0.0], y: [0.0], z: [0.0] };
	let noise: AxesBatch = { x: [0.0], y: [0.0], z: [0.0] };
	// What a step without noise keeps: no spin, and sizes as they are.
	let looks: NoiseLooks = { spins: [0.0], swells: [0.0] };
	for (let k = 0; k < BATCH; k++) { looks.swells[k] = 1.0; }
	for (let at = 0; at < aged; at += BATCH) {
		const m: int32 = batchSize(aged, at);
		readAxes(sys.data, stride, POS_X, at, m, p);
		readAxes(sys.data, stride, VEL_X, at, m, v);
		readBatch(sys, s.h, steady, at, m, b, a);
		if (sys.asset.velocityOverLifetime.enabled) { flowOverLifetime(sys, s, b, p, m, a); }
		if (inherits) { inheritCurrent(sys, b, m, a); }
		if (sys.asset.forceOverLifetime.enabled) { forceOverLifetime(sys, s, b, m, v); }
		if (drawsGravity) { drawFalls(sys, s.emitterN, b, m); }
		if (sys.asset.accelerations.enabled) { accelerate(sys, s, b, p, m, v); }
		if (drawsGravity || steady != 0.0) { fall(s.gravity, b, m, v); }
		if (s.forces.length > 0) { throughForceFields(sys, s, b, p, m, v); }
		if (sys.asset.vectorField.enabled) { followVectorField(sys, s, b, p, m, v); }
		if (sys.asset.conformToSphere.enabled) { drawToSphere(s, b, p, m, v); }
		if (sys.asset.conformToSdf.enabled) { drawToSdf(sys, s, b, p, m, v); }
		if (noises) {
			readNoise(fields, s.field, p, at, m, noise);
			noisePushes(sys, b, m, noise, looks);
			addAxes(noise, m, a);
		}
		if (limits) { drag(sys, b, m, v); }
		// Godot steers after its forces and damping, before the velocity limit (cpp:1039-1062).
		if (steers) {
			readNoise(directions, s.turbulence, p, at, m, noise);
			steer(sys, b, noise, m, v, a);
		}
		if (limits) { limitVelocity(sys, s, b, a, m, v); }
		if (keeps) { keepBatch(sys, at, m, a, b, looks); }
		addAxes(v, m, a);
		if (sys.asset.space2D) { flatten(m, a, v); }
		writeAxes(sys.data, stride, VEL_X, at, m, v);
		writeAxes(sys.data, stride, MOVE_X, at, m, a);
		if (visits) { continue; }
		advance(b, a, m, p);
		writeAxes(sys.data, stride, POS_X, at, m, p);
	}
}

// Reads what the modules read of a batch, and puts what they set at where a step starts it.
@inline function readBatch(
	sys: Borrow<ParticleSystem>, h: float32, steady: float32, at: int32, m: int32,
	ref b: MotionBatch, ref a: AxesBatch,
): void {
	const seeds = sys.seeds[at..at + m];
	for (let k = 0; k < m; k++) { b.seeds[k] = seeds[k]; }
	readColumn(sys.data, sys.stride, LIFETIME, at, m, b.lifetimes);
	readColumn(sys.data, sys.stride, PENDING, at, m, b.dts);
	readColumn(sys.data, sys.stride, AGE, at, m, b.tNs);
	readColumn(sys.data, sys.stride, SIZE_X, at, m, b.sizes);
	for (let k = 0; k < m; k++) {
		b.dts[k] = b.dts[k] >= 0.0 ? b.dts[k] : h;
		b.tNs[k] = saturate(b.tNs[k] / b.lifetimes[k]);
		b.falls[k] = steady;
		b.scales[k] = 1.0;
		a.x[k] = 0.0;
		a.y[k] = 0.0;
		a.z[k] = 0.0;
	}
}

@inline function fall(gravity: Vec3, b: Borrow<MotionBatch>, m: int32, ref v: AxesBatch): void {
	for (let k = 0; k < m; k++) {
		const g: float32 = b.falls[k] * b.dts[k];
		v.x[k] = v.x[k] + gravity.x * g;
		v.y[k] = v.y[k] + gravity.y * g;
		v.z[k] = v.z[k] + gravity.z * g;
	}
}

@inline function addAxes(more: Borrow<AxesBatch>, m: int32, ref a: AxesBatch): void {
	addBatch(a.x, more.x, m);
	addBatch(a.y, more.y, m);
	addBatch(a.z, more.z, m);
}

@inline function flatten(m: int32, ref a: AxesBatch, ref v: AxesBatch): void {
	for (let k = 0; k < m; k++) {
		a.z[k] = 0.0;
		v.z[k] = 0.0;
	}
}

// Leaves the passes after this one what the batch at `at` read and drew.
@inline function keepBatch(
	ref sys: ParticleSystem, at: int32, m: int32, a: Borrow<AxesBatch>, b: Borrow<MotionBatch>,
	looks: Borrow<NoiseLooks>,
): void {
	writeAxes(sys.kept, sys.stride, KEPT_X, at, m, a);
	writeColumn(sys.kept, sys.stride, KEPT_SCALE, at, m, b.scales);
	writeColumn(sys.kept, sys.stride, KEPT_SPIN, at, m, looks.spins);
	writeColumn(sys.kept, sys.stride, KEPT_SIZE, at, m, looks.swells);
	writeColumn(sys.kept, sys.stride, KEPT_LIFE, at, m, b.tNs);
}

// speedModifier scales the displacement only; the stored velocity keeps its full value.
@inline function advance(
	b: Borrow<MotionBatch>, move: Borrow<AxesBatch>, m: int32, ref p: AxesBatch,
): void {
	for (let k = 0; k < m; k++) {
		const reach: float32 = b.scales[k] * b.dts[k];
		p.x[k] = p.x[k] + move.x[k] * reach;
		p.y[k] = p.y[k] + move.y[k] * reach;
		p.z[k] = p.z[k] + move.z[k] * reach;
	}
}
