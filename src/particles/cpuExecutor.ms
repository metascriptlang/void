// The CPU target of the block executor: T0's packed columns (system.ms), live particles in slots
// 0..count-1, a dead one replaced by the last as Unity's CPU removal does, every particle run
// through the blocks of simBlocks.ms that the GPU target's kernels call.

import {
	DRAW_COLOR_LIFE, DRAW_FORCE, DRAW_SIZE_LIFE, DRAW_TURBULENCE, SimParams, SimParticle, SimStep, ageParticle, initParticle, isDead, moveParticle,
	simParams, spawnSeed,
} from "./simBlocks";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, PARTICLE_COLUMNS, PENDING, POS_X, POS_Y, POS_Z, SIZE_X, SIZE_Y,
	SIZE_Z, VEL_X, VEL_Y, VEL_Z, columnStride,
} from "./columns";
import { ParticleSystemAsset } from "./asset";
import { CompiledCurves } from "./compiled";
import { ParticleColor, unitDraw } from "./curve";
import { saturate, vec3f } from "../shader/std";

export struct CpuSimState {
	columns: Vec<float32>;
	seeds: Vec<uint32>;
	count: int32;
	capacity: int32;
	stride: int32;
	spawned: uint32;
}

export function create(this typeof CpuSimState, capacity: int32): CpuSimState {
	const stride = columnStride(capacity);
	let columns: Vec<float32> = [];
	columns.length = PARTICLE_COLUMNS * stride;
	let seeds: Vec<uint32> = [];
	seeds.length = capacity;
	return { columns, seeds, count: 0, capacity, stride, spawned: 0 };
}

export function loadParticle(sim: CpuSimState, i: int32): SimParticle {
	const at = (c: int32): float32 => sim.columns[c * sim.stride + i];
	return {
		position: vec3f(at(POS_X), at(POS_Y), at(POS_Z)),
		velocity: vec3f(at(VEL_X), at(VEL_Y), at(VEL_Z)),
		age: at(AGE),
		lifetime: at(LIFETIME),
		pending: at(PENDING),
	};
}

function storeParticle(ref sim: CpuSimState, i: int32, p: SimParticle): void {
	const s = sim.stride;
	sim.columns[POS_X * s + i] = p.position.x;
	sim.columns[POS_Y * s + i] = p.position.y;
	sim.columns[POS_Z * s + i] = p.position.z;
	sim.columns[VEL_X * s + i] = p.velocity.x;
	sim.columns[VEL_Y * s + i] = p.velocity.y;
	sim.columns[VEL_Z * s + i] = p.velocity.z;
	sim.columns[AGE * s + i] = p.age;
	sim.columns[LIFETIME * s + i] = p.lifetime;
	sim.columns[PENDING * s + i] = p.pending;
}

// The size and colour of slot i at its age, as T0's writeAppearance evaluates sizeOverLifetime and
// colorOverLifetime of `a` from its compiled curves `c`.
function writeLooks(ref sim: CpuSimState, i: int32, s: SimParams, p: SimParticle, a: ParticleSystemAsset, c: CompiledCurves): void {
	const st = sim.stride;
	const seed = sim.seeds[i];
	const tN = saturate(p.age / p.lifetime);
	let sx = s.startSize.x;
	let sy = s.startSize.y;
	let sz = s.startSize.z;
	if (a.sizeOverLifetime.enabled) {
		const r = unitDraw(seed, DRAW_SIZE_LIFE);
		const x = c.sizeX.evaluate(tN, r);
		const separate = a.sizeOverLifetime.separateAxes;
		sx = sx * x;
		sy = sy * (separate ? c.sizeY.evaluate(tN, r) : x);
		sz = sz * (separate ? c.sizeZ.evaluate(tN, r) : x);
	}
	sim.columns[SIZE_X * st + i] = sx;
	sim.columns[SIZE_Y * st + i] = sy;
	sim.columns[SIZE_Z * st + i] = sz;
	let color: ParticleColor = { r: s.startColor.x, g: s.startColor.y, b: s.startColor.z, a: s.startColor.w };
	if (a.colorOverLifetime.enabled) {
		color = color.times(a.colorOverLifetime.color.evaluate(tN, unitDraw(seed, DRAW_COLOR_LIFE)));
	}
	sim.columns[COLOR_R * st + i] = color.r;
	sim.columns[COLOR_G * st + i] = color.g;
	sim.columns[COLOR_B * st + i] = color.b;
	sim.columns[COLOR_A * st + i] = color.a;
}

function moveLooks(ref sim: CpuSimState, to: int32, from: int32): void {
	for (const col of [SIZE_X, SIZE_Y, SIZE_Z, COLOR_R, COLOR_G, COLOR_B, COLOR_A]) {
		sim.columns[col * sim.stride + to] = sim.columns[col * sim.stride + from];
	}
}

// One step: the spawns that fit, then every live particle aged, killed or moved, its turbulence
// influence, size and colour over the curves T0 compiled into `c` where the step's motion and looks
// name a table row.
export function stepCpu(ref sim: CpuSimState, step: SimStep, a: ParticleSystemAsset, c: CompiledCurves): void {
	const s: SimParams = simParams(step, sim.stride as uint32, sim.capacity as uint32, sim.spawned, 0, 1);
	let spawned: uint32 = 0;
	for (const run of step.spawns.runs) {
		for (let k = 0; k < (run.cycle.x as int32); k++) {
			if (sim.count < sim.capacity) {
				const seed = spawnSeed(s, spawned);
				sim.seeds[sim.count] = seed;
				storeParticle(sim, sim.count, initParticle(s, step.spawns.emitter, step.spawns.shape, run, seed, k as float32));
				sim.count = sim.count + 1;
			}
			spawned = spawned + 1;
		}
	}
	sim.spawned = sim.spawned + spawned;
	let i: int32 = 0;
	while (i < sim.count) {
		const aged = ageParticle(loadParticle(sim, i), s);
		if (isDead(aged)) {
			sim.count = sim.count - 1;
			storeParticle(sim, i, loadParticle(sim, sim.count));
			moveLooks(sim, i, sim.count);
			sim.seeds[i] = sim.seeds[sim.count];
			continue;
		}
		const tN = saturate(aged.age / aged.lifetime);
		const influence = s.motion.x >= 0.0 ?
			saturate(c.turbulenceInfluence.evaluate(tN, unitDraw(sim.seeds[i], DRAW_TURBULENCE))) : saturate(s.turbulence.z);
		const r = unitDraw(sim.seeds[i], DRAW_FORCE);
		const force = s.motion.y >= 0.0 ?
			vec3f(c.forceX.evaluate(tN, r), c.forceY.evaluate(tN, r), c.forceZ.evaluate(tN, r)) : vec3f(0.0, 0.0, 0.0);
		const moved = moveParticle(aged, s, influence, force);
		storeParticle(sim, i, moved);
		writeLooks(sim, i, s, moved, a, c);
		i = i + 1;
	}
}
