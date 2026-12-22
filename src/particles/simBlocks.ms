// The simulation blocks both targets run (docs/PARTICLES.md T2; ledger
// ~/metascript/.wt/traces/void-particles/gpu-executor.md): each is a function in the shader
// vocabulary over one particle, called between a load and a store of its columns, the shape of
// Unity VFX Graph's ${VFXProcessBlocks} (VFXCodeGenerator.cs:708 @09e812d). The CPU target calls
// them from cpuExecutor.ms, the GPU target from the kernels of gpuExecutor.ms.

import { unitDraw } from "./curve";
import { NoiseDrift, noiseDrift, turbulenceDirection } from "./noise";
import { mix } from "./curve";
import { ShapeRows, ShapeSpot, shapeSpot } from "./shapeBlock";
import { EmitterRows, SpawnInstant, SpawnRun, StepSpawns, runInstant } from "./spawnRun";
import { Vec3f, Vec4f, sqrt, vec2i, vec2u, vec3f, vec4f } from "../shader/std";

// T0's draw of startLifetime.
const DRAW_LIFETIME: uint32 = 1;
// T0's draws of colorOverLifetime, sizeOverLifetime, turbulence's influence and forceOverLifetime,
// which both targets read.
export const DRAW_COLOR_LIFE: uint32 = 17;
export const DRAW_SIZE_LIFE: uint32 = 19;
export const DRAW_TURBULENCE: uint32 = 39;
export const DRAW_FORCE: uint32 = 15;

// One step's inputs, the same for every particle, as the vec4 rows a GL uniform block carries.
// A count rides a float exactly below 2^24; a 32-bit word rides as two 16-bit halves.
export struct SimParams {
	// xyz scene gravity, w the step in seconds.
	gravity: Vec4f;
	// x strength, y shader scale (shaderNoiseScale), z influence when it is a constant.
	turbulence: Vec4f;
	// The turbulence field's NoiseDrift at the frame's TIME: its whole cells, then the rest.
	driftCell: Vec4f;
	driftFraction: Vec4f;
	// x shortest and y longest lifetime, z the start speed; w unused.
	lifetime: Vec4f;
	// x column stride, y capacity, z the spawns of the dispatch, w the counter of the alive list
	// the step reads (the other list's is 3 - w).
	counts: Vec4f;
	// The spawns before the dispatch (xy) and the system's seed (zw), each as low and high halves.
	words: Vec4f;
	// xyz the start size; w unused.
	startSize: Vec4f;
	startColor: Vec4f;
	// The table rows of the system's curves (simTables.ms SimCurves).
	looks: Vec4f;
	motion: Vec4f;
}

// What the app sets for one step; packed into SimParams by simParams.
export struct SimStep {
	gravity: Vec3f;
	dt: float32;
	speed: float32;
	// x strength, y shader scale, z influence; w unused.
	turbulence: Vec4f;
	// Godot's TIME for turbulence: the frame's total time.
	turbulenceTime: float64;
	// xyz the field's drift per second, w its random speed.
	turbulenceSpeed: Vec4f;
	lifetimeMin: float32;
	lifetimeMax: float32;
	spawns: StepSpawns;
	systemSeed: uint32;
	startSize: Vec3f;
	startColor: Vec4f;
	// SimCurves.looks and SimCurves.motion of the system's tables.
	looks: Vec4f;
	motion: Vec4f;
}

// A cell of the column buffer and a word of a list, as a storage array's element.
export struct Column {
	v: float32;
}

export struct Word {
	v: uint32;
}

// Counts past this lose exactness in a float row.
export const SIM_COUNT_LIMIT: uint32 = 16777216;

function exact(name: string, v: uint32): float32 {
	if (v >= SIM_COUNT_LIMIT) { throw new Error(`simParams: ${name} ${v} is past ${SIM_COUNT_LIMIT}, the largest a float row carries exactly`); }
	return v as float32;
}

export function simParams(
	step: SimStep, stride: uint32, capacity: uint32, spawnBase: uint32, spawnCount: uint32, readSlot: uint32,
): SimParams {
	const t: float64 = step.turbulenceTime;
	const drift: NoiseDrift = noiseDrift(
		t * step.turbulenceSpeed.x, t * step.turbulenceSpeed.y, t * step.turbulenceSpeed.z, t * step.turbulenceSpeed.w,
	);
	return {
		gravity: vec4f(step.gravity.x, step.gravity.y, step.gravity.z, step.dt),
		turbulence: vec4f(step.turbulence.x, step.turbulence.y, step.turbulence.z, 0.0),
		driftCell: drift.cell,
		driftFraction: drift.fraction,
		lifetime: vec4f(step.lifetimeMin, step.lifetimeMax, step.speed, 0.0),
		counts: vec4f(exact("stride", stride), exact("capacity", capacity), exact("spawnCount", spawnCount), readSlot as float32),
		words: vec4f(
			(spawnBase & 0xFFFF) as float32, (spawnBase >> 16) as float32,
			(step.systemSeed & 0xFFFF) as float32, (step.systemSeed >> 16) as float32,
		),
		startSize: vec4f(step.startSize.x, step.startSize.y, step.startSize.z, 0.0),
		startColor: step.startColor,
		looks: step.looks,
		motion: step.motion,
	};
}

function count(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

export function simStride(s: SimParams): uint32 { return count(s.counts.x); }
export function simSpawnCount(s: SimParams): uint32 { return count(s.counts.z); }
export function simReadSlot(s: SimParams): uint32 { return count(s.counts.w); }
export function simWriteSlot(s: SimParams): uint32 { return 3 - count(s.counts.w); }

export struct SimParticle {
	position: Vec3f;
	velocity: Vec3f;
	age: float32;
	lifetime: float32;
	// Seconds between its birth and the end of the step it was born in, -1 once it has stepped.
	pending: float32;
}

export function spawnSeed(s: SimParams, k: uint32): uint32 {
	const base: uint32 = count(s.words.x) | (count(s.words.y) << 16);
	const seed: uint32 = count(s.words.z) | (count(s.words.w) << 16);
	return mix(seed, base + k + 1);
}

// Particle `k` of `run`: placed and headed by the shape through the emitter's matrix, where the
// emitter was when it was born, at the start speed (T0's spawnAt).
export function initParticle(
	s: SimParams, e: EmitterRows, shape: ShapeRows, run: SpawnRun, seed: uint32, k: float32,
): SimParticle {
	const born: SpawnInstant = runInstant(run, k);
	const spot: ShapeSpot = shapeSpot(shape, seed, vec4f(
		run.place.x + k, run.place.y, e.timers.x - e.timers.y * born.age, e.timers.z - e.timers.w * born.age,
	));
	const p: Vec3f = spot.position;
	const speed: float32 = s.lifetime.z;
	const v: Vec3f = vec3f(spot.direction.x * speed, spot.direction.y * speed, spot.direction.z * speed);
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
		age: 0.0,
		lifetime: s.lifetime.x + (s.lifetime.y - s.lifetime.x) * unitDraw(seed, DRAW_LIFETIME),
		pending: born.age,
	};
}

// Ages the particle by its step; one older than its lifetime is dead and nothing else moves.
export function ageParticle(p: SimParticle, s: SimParams): SimParticle {
	const dt: float32 = p.pending >= 0.0 ? p.pending : s.gravity.w;
	return { position: p.position, velocity: p.velocity, age: p.age + dt, lifetime: p.lifetime, pending: p.pending };
}

export function isDead(p: SimParticle): boolean {
	return p.age > p.lifetime;
}

// forceOverLifetime's `force`, then gravity, as T0 adds them, then Godot's turbulence
// (particle_process_material.cpp:1039-1062 @f62fdbde) at the particle's `influence` in [0, 1], then
// the move, over the particle's step.
export function moveParticle(p: SimParticle, s: SimParams, influence: float32, force: Vec3f): SimParticle {
	const dt: float32 = p.pending >= 0.0 ? p.pending : s.gravity.w;
	const pushed: Vec3f = vec3f(p.velocity.x + force.x * dt, p.velocity.y + force.y * dt, p.velocity.z + force.z * dt);
	let v: Vec3f = vec3f(pushed.x + s.gravity.x * dt, pushed.y + s.gravity.y * dt, pushed.z + s.gravity.z * dt);
	if (influence > 0.0) {
		const drift: NoiseDrift = { cell: s.driftCell, fraction: s.driftFraction };
		const d: Vec3f = turbulenceDirection(p.position, s.turbulence.x, s.turbulence.y, drift);
		const k: float32 = sqrt(v.x * v.x + v.y * v.y + v.z * v.z) * (1.0 + (1.0 - influence) * 0.2);
		v = vec3f(
			v.x + (d.x * k - v.x) * influence, v.y + (d.y * k - v.y) * influence, v.z + (d.z * k - v.z) * influence,
		);
	}
	return {
		position: vec3f(p.position.x + v.x * dt, p.position.y + v.y * dt, p.position.z + v.z * dt),
		velocity: v,
		age: p.age,
		lifetime: p.lifetime,
		pending: -1.0,
	};
}
