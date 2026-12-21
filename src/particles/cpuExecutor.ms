// The CPU target of the block executor: T0's packed columns (system.ms), live particles in slots
// 0..count-1, a dead one replaced by the last as Unity's CPU removal does, every particle run
// through the blocks of simBlocks.ms that the GPU target's kernels call.

import {
	SimParams, SimParticle, SimStep, ageParticle, initParticle, isDead, moveParticle, simParams, spawnSeed,
} from "./simBlocks";
import { AGE, LIFETIME, PARTICLE_COLUMNS, PENDING, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, columnStride } from "./columns";
import { vec3f } from "../shader/std";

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

// One step: the spawns that fit, then every live particle aged, killed or moved.
export function stepCpu(ref sim: CpuSimState, step: SimStep): void {
	const s: SimParams = simParams(step, sim.stride as uint32, sim.capacity as uint32, sim.spawned, 1);
	const room = sim.capacity - sim.count;
	const born = Math.min(step.spawnCount as int32, room);
	for (let k = 0; k < born; k++) {
		const seed = spawnSeed(s, k as uint32);
		sim.seeds[sim.count] = seed;
		storeParticle(sim, sim.count, initParticle(s, seed, k as uint32));
		sim.count = sim.count + 1;
	}
	sim.spawned = sim.spawned + step.spawnCount;
	let i: int32 = 0;
	while (i < sim.count) {
		const aged = ageParticle(loadParticle(sim, i), s);
		if (isDead(aged)) {
			sim.count = sim.count - 1;
			storeParticle(sim, i, loadParticle(sim, sim.count));
			sim.seeds[i] = sim.seeds[sim.count];
			continue;
		}
		storeParticle(sim, i, moveParticle(aged, s));
		i = i + 1;
	}
}
