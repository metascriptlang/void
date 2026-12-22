// The simulation blocks both targets run (docs/PARTICLES.md T2; ledger
// ~/metascript/.wt/traces/void-particles/gpu-executor.md): each is a function in the shader
// vocabulary over one particle, called between a load and a store of its columns, the shape of
// Unity VFX Graph's ${VFXProcessBlocks} (VFXCodeGenerator.cs:708 @09e812d). The CPU target calls
// them from cpuExecutor.ms, the GPU target from the kernels of gpuExecutor.ms.

import { NoiseDrift, noiseDrift, turbulenceDirection } from "./noise";
import { mix } from "./curve";
import { ShapeRows, ShapeSpot, lengthSquared, scaled, shapeSpot, unitOrZero } from "./shapeBlock";
import { AxisRows, EmitterRows, SpawnInstant, SpawnRun, StepSpawns } from "./spawnRun";
import { Vec3f, Vec4f, pow, saturate, sin, sqrt, vec2i, vec2u, vec3f, vec4f } from "../shader/std";

// T0's draws of the values both targets read.
export const DRAW_LIFETIME: uint32 = 1;
export const DRAW_SPEED: uint32 = 2;
export const DRAW_SIZE: uint32 = 3;
export const DRAW_SIZE_Y: uint32 = 4;
export const DRAW_SIZE_Z: uint32 = 5;
export const DRAW_COLOR: uint32 = 10;
export const DRAW_COLOR_LIFE: uint32 = 17;
export const DRAW_SIZE_LIFE: uint32 = 19;
export const DRAW_TURBULENCE: uint32 = 39;
export const DRAW_FORCE: uint32 = 15;
export const DRAW_VELOCITY: uint32 = 12;
export const DRAW_LIMIT: uint32 = 13;
export const DRAW_COLOR_SPEED: uint32 = 18;
export const DRAW_SIZE_SPEED: uint32 = 20;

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
	// x column stride, y capacity, z the spawns of the dispatch, w the counter of the alive list
	// the step reads (the other list's is 3 - w).
	counts: Vec4f;
	// The spawns before the dispatch (xy) and the system's seed (zw), each as low and high halves.
	words: Vec4f;
	// The table rows of the system's curves (simTables.ms SimCurves).
	start: Vec4f;
	startSize: Vec4f;
	looks: Vec4f;
	motion: Vec4f;
	speedLooks: Vec4f;
	// xyz the emitter in the simulation's space, w unused.
	origin: Vec4f;
	acrossX: Vec4f;
	acrossY: Vec4f;
	acrossZ: Vec4f;
}

// What the app sets for one step; packed into SimParams by simParams.
export struct SimStep {
	gravity: Vec3f;
	dt: float32;
	// x strength, y shader scale, z influence; w unused.
	turbulence: Vec4f;
	// Godot's TIME for turbulence: the frame's total time.
	turbulenceTime: float64;
	// xyz the field's drift per second, w its random speed.
	turbulenceSpeed: Vec4f;
	spawns: StepSpawns;
	systemSeed: uint32;
	// The rows of the system's SimCurves.
	start: Vec4f;
	startSize: Vec4f;
	looks: Vec4f;
	motion: Vec4f;
	speedLooks: Vec4f;
	origin: Vec3f;
	// From the space the system does not simulate in to the one it does.
	across: AxisRows;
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
		counts: vec4f(exact("stride", stride), exact("capacity", capacity), exact("spawnCount", spawnCount), readSlot as float32),
		words: vec4f(
			(spawnBase & 0xFFFF) as float32, (spawnBase >> 16) as float32,
			(step.systemSeed & 0xFFFF) as float32, (step.systemSeed >> 16) as float32,
		),
		start: step.start,
		startSize: step.startSize,
		looks: step.looks,
		motion: step.motion,
		speedLooks: step.speedLooks,
		origin: vec4f(step.origin, 0.0),
		acrossX: step.across.x,
		acrossY: step.across.y,
		acrossZ: step.across.z,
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
	// T0's MOVE columns: the velocity plus velocityOverLifetime's, before speedModifier.
	move: Vec3f;
	age: float32;
	lifetime: float32;
	// Seconds between its birth and the end of the step it was born in, -1 once it has stepped.
	pending: float32;
}

// startLifetime, startSpeed, startSize and startColor of one particle, drawn at its cycle time.
export struct StartValues {
	lifetime: float32;
	speed: float32;
	size: Vec3f;
	color: Vec4f;
}

export function spawnSeed(s: SimParams, k: uint32): uint32 {
	const base: uint32 = count(s.words.x) | (count(s.words.y) << 16);
	const seed: uint32 = count(s.words.z) | (count(s.words.w) << 16);
	return mix(seed, base + k + 1);
}

// Particle `k` of `run`, born at `born` with `start`: placed and headed by the shape through the
// emitter's matrix, where the emitter was at that instant (T0's spawnAt).
export function initParticle(
	e: EmitterRows, shape: ShapeRows, run: SpawnRun, born: SpawnInstant, start: StartValues,
	seed: uint32, k: float32,
): SimParticle {
	const spot: ShapeSpot = shapeSpot(shape, seed, vec4f(
		run.place.x + k, run.place.y, e.timers.x - e.timers.y * born.age, e.timers.z - e.timers.w * born.age,
	));
	const p: Vec3f = spot.position;
	const v: Vec3f = vec3f(
		spot.direction.x * start.speed, spot.direction.y * start.speed, spot.direction.z * start.speed,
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
		position: p.position, velocity: p.velocity, move: p.move, age: p.age + particleStep(p, s), lifetime: p.lifetime,
		pending: p.pending,
	};
}

export function isDead(p: SimParticle): boolean {
	return p.age > p.lifetime;
}

// `v` of a module whose space is not the simulation's when `crosses` is 1.
export function intoSimulation(s: SimParams, v: Vec3f, crosses: float32): Vec3f {
	if (crosses == 0.0) { return v; }
	return vec3f(
		v.x * s.acrossX.x + v.y * s.acrossX.y + v.z * s.acrossX.z,
		v.x * s.acrossY.x + v.y * s.acrossY.y + v.z * s.acrossY.z,
		v.x * s.acrossZ.x + v.y * s.acrossZ.y + v.z * s.acrossZ.z,
	);
}

// Where `v` lies in [low, high], from 0 to 1.
export function within(low: float32, high: float32, v: float32): float32 {
	return saturate((v - low) / (high - low));
}

// How far turning `v` about X, then Y, then Z by the angles of `turn` moves it.
function turnOffset(v: Vec3f, turn: Vec3f): Vec3f {
	const half: Vec3f = vec3f(sin(turn.x * 0.5), sin(turn.y * 0.5), sin(turn.z * 0.5));
	const cosLess1: Vec3f = vec3f(-2.0 * half.x * half.x, -2.0 * half.y * half.y, -2.0 * half.z * half.z);
	const sine: Vec3f = vec3f(sin(turn.x), sin(turn.y), sin(turn.z));
	const x: Vec3f = vec3f(0.0, v.y * cosLess1.x - v.z * sine.x, v.y * sine.x + v.z * cosLess1.x);
	const a: Vec3f = v + x;
	const y: Vec3f = x + vec3f(a.x * cosLess1.y + a.z * sine.y, 0.0, a.z * cosLess1.y - a.x * sine.y);
	const c: Vec3f = v + y;
	return y + vec3f(c.x * cosLess1.z - c.y * sine.z, c.x * sine.z + c.y * cosLess1.z, 0.0);
}

// velocityOverLifetime's orbital and radial parts for a particle `from` the orbit's centre: Godot's
// exact orbit, the offset turned by the step's angle so the radius holds, and a pull that never
// overshoots the centre in one step.
export function orbitVelocity(from: Vec3f, orbital: Vec3f, radial: float32, dt: float32): Vec3f {
	let v: Vec3f = vec3f(0.0, 0.0, 0.0);
	if ((orbital.x != 0.0 || orbital.y != 0.0 || orbital.z != 0.0) && dt > 0.0) {
		v = scaled(turnOffset(from, scaled(orbital, dt)), 1.0 / dt);
	}
	if (radial != 0.0) {
		const distance: float32 = sqrt(lengthSquared(from));
		let push: float32 = radial;
		if (push < 0.0 && -push * dt > distance) { push = dt > 0.0 ? -distance / dt : 0.0; }
		v = v + scaled(unitOrZero(from), push);
	}
	return v;
}

// The drag on a particle `width` wide, over its cross-section.
export function dragBySize(drag: float32, width: float32): float32 {
	const radius: float32 = width * 0.5;
	return drag * 3.141592653589793 * radius * radius;
}

// limitVelocityOverLifetime's drag: a fixed amount off the speed, the direction kept, times the
// speed squared when `bySpeed` is 1 (tests/unity/goldens/drag1_size2_speed10*).
export function dragged(v: Vec3f, drag: float32, bySpeed: float32, dt: float32): Vec3f {
	const speed: float32 = sqrt(lengthSquared(v));
	if (!(drag > 0.0 && speed > 0.0)) { return v; }
	const slower: float32 = speed - (bySpeed == 1.0 ? drag * speed * speed : drag) * dt;
	return slower > 0.0 ? scaled(v, slower / speed) : vec3f(0.0, 0.0, 0.0);
}

// The signed part of `v` beyond `cap` in magnitude.
function excess(v: float32, cap: float32): float32 {
	if (v > cap) { return v - cap; }
	if (v < -cap) { return v + cap; }
	return 0.0;
}

// `velocity` after limitVelocityOverLifetime clamps its sum with `animated`: a cap on each axis when
// cap.w is 1, else cap.x on the speed. The excess decays by (1 - dampen) every 1/30 s at any step
// size (tests/unity/goldens/limit_velocity_dampen05_dt30, _dt60).
export function limited(velocity: Vec3f, animated: Vec3f, cap: Vec4f, dampen: float32, dt: float32): Vec3f {
	if (!(dt > 0.0)) { return velocity; }
	const removed: float32 = 1.0 - pow(1.0 - dampen, 30.0 * dt);
	const total: Vec3f = velocity + animated;
	if (cap.w == 1.0) {
		return velocity - scaled(
			vec3f(excess(total.x, cap.x), excess(total.y, cap.y), excess(total.z, cap.z)), removed,
		);
	}
	const speed: float32 = sqrt(lengthSquared(total));
	if (speed > cap.x) { return velocity - scaled(total, removed * (speed - cap.x) / speed); }
	return velocity;
}

// What a particle's modules give its move, evaluated at its age.
export struct MoveValues {
	// turbulence.influence in [0, 1].
	influence: float32;
	force: Vec3f;
	// velocityOverLifetime's velocity, set anew each step and never kept, and its speedModifier.
	animated: Vec3f;
	speedScale: float32;
	drag: float32;
	dragBySpeed: float32;
	// limited's cap, its w -1 when the module is off.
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

// The move over the particle's step, in T0's order: force, gravity, drag, Godot's turbulence
// (particle_process_material.cpp:1039-1062 @f62fdbde), the limit.
export function moveParticle(p: SimParticle, s: SimParams, m: MoveValues): SimParticle {
	const dt: float32 = particleStep(p, s);
	const pushed: Vec3f = p.velocity + scaled(m.force, dt);
	let v: Vec3f = vec3f(pushed.x + s.gravity.x * dt, pushed.y + s.gravity.y * dt, pushed.z + s.gravity.z * dt);
	if (m.drag > 0.0) { v = dragged(v, m.drag, m.dragBySpeed, dt); }
	let animated: Vec3f = m.animated;
	if (m.influence > 0.0) {
		const drift: NoiseDrift = { cell: s.driftCell, fraction: s.driftFraction };
		const toward: Vec3f = turbulenceDirection(p.position, s.turbulence.x, s.turbulence.y, drift);
		v = steered(v, toward, m.influence);
		animated = steered(animated, toward, m.influence);
	}
	if (m.cap.w >= 0.0) { v = limited(v, animated, m.cap, m.dampen, dt); }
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
