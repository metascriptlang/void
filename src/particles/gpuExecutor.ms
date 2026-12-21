// The GPU target of the block executor (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md). State stays on the GPU and nothing is read back: T0's column buffer, Unity's
// dead stack popped by Init up to a snapshot of its count (VFXInit.template:117-121,186-189
// @09e812d) and pushed by Update (VFXUpdate.template:119-123), and hanabi's two alive lists,
// Update walking one by an indirect dispatch and appending survivors to the other
// (vfx_update.wesl:171-189 @e5d3279). A step is four dispatches in one compute pass:
// init, args (the read list's count into the update's workgroups), update, finish (snapshot the
// dead count, empty the list the next step writes, and set the draw's instance count to the alive
// list's length, so the draw reads the count where the GPU wrote it, as Unity's output does).

import {
	Column, SimParams, SimParticle, SimStep, Word, ageParticle, initParticle, isDead, moveParticle, simParams,
	simReadSlot, simSpawnCount, simStride, simWriteSlot, spawnSeed,
} from "./simBlocks";
import { AGE, LIFETIME, PARTICLE_COLUMNS, PENDING, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, columnStride } from "./columns";
import { shaderCompute } from "../shader/program";
import { AtomicU32, Vec3u, Vec4f, access, atomicAdd, atomicLoad, atomicStore, atomicSub, binding, builtin, min, vec2i, vec2u, vec3f, vec4f } from "../shader/std";
import { DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, DOOR_BUFFER_VERTEX, doorDestroyBuffer, doorMakeBufferOf } from "../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass,
	computeDispatch, computeDispatchIndirect, computePipelineFor, endComputePass,
} from "../gpu/doorCompute.ms";

export const SIM_WORKGROUP: int32 = 64;

// The counters buffer: the dead stack's height, the two alive lists' lengths, and the dead
// height Init may pop down to this step.
export const COUNT_DEAD: int32 = 0;
export const COUNT_LIST_A: int32 = 1;
export const COUNT_LIST_B: int32 = 2;
export const COUNT_DEAD_SNAPSHOT: int32 = 3;

// The args buffer: the update's three dispatch words, then from byte DRAW_RECORD_OFFSET the
// indexed indirect draw record of one quad per alive particle (index count, instance count, first
// index, base vertex, first instance).
export const QUAD_INDICES: uint32 = 6;
export const DRAW_RECORD_OFFSET: int64 = 16;
const DRAW_INSTANCES_WORD: int32 = 5;
const ARGS_WORDS: int32 = 9;

// Storage slots, the same in every kernel that binds them.
const SLOT_COLUMNS: int32 = 0;
const SLOT_SEEDS: int32 = 1;
const SLOT_DEAD: int32 = 2;
const SLOT_COUNTERS: int32 = 3;
const SLOT_READ: int32 = 4;
const SLOT_WRITE: int32 = 5;
const SLOT_ARGS: int32 = 6;
const SLOTS: int32 = 7;

export struct SimInput {
	@builtin(globalInvocationId) id: Vec3u;
}

export struct Counter {
	v: AtomicU32;
}

export struct InitBindings {
	@binding(0) params: SimParams;
	@binding(0) @access(read_write) columns: Column[];
	@binding(1) @access(read_write) seeds: Word[];
	@binding(2) @access(read_write) dead: Word[];
	@binding(3) @access(read_write) counters: Counter[];
	@binding(4) @access(read_write) readList: Word[];
}

export struct ArgsBindings {
	@binding(0) params: SimParams;
	@binding(3) @access(read_write) counters: Counter[];
	@binding(6) @access(read_write) args: Word[];
}

export struct UpdateBindings {
	@binding(0) params: SimParams;
	@binding(0) @access(read_write) columns: Column[];
	@binding(2) @access(read_write) dead: Word[];
	@binding(3) @access(read_write) counters: Counter[];
	@binding(4) @access(read_write) readList: Word[];
	@binding(5) @access(read_write) writeList: Word[];
}

export struct FinishBindings {
	@binding(0) params: SimParams;
	@binding(3) @access(read_write) counters: Counter[];
	@binding(6) @access(read_write) args: Word[];
}

function cell(column: int32, stride: uint32, slot: uint32): uint32 {
	return vec2u(vec2i(column, 0)).x * stride + slot;
}

export function simInitCs(input: SimInput, b: InitBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, origin: b.params.origin, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction, lifetime: b.params.lifetime,
		counts: b.params.counts,
		words: b.params.words,
	};
	const k = input.id.x;
	const free = atomicLoad(b.counters[COUNT_DEAD_SNAPSHOT].v);
	if (k >= min(simSpawnCount(s), free)) { return; }
	const top = atomicSub(b.counters[COUNT_DEAD].v, 1);
	const slot = b.dead[top - 1].v;
	const seed = spawnSeed(s, k);
	const p = initParticle(s, seed, k);
	const stride = simStride(s);
	b.seeds[slot].v = seed;
	b.columns[cell(POS_X, stride, slot)].v = p.position.x;
	b.columns[cell(POS_Y, stride, slot)].v = p.position.y;
	b.columns[cell(POS_Z, stride, slot)].v = p.position.z;
	b.columns[cell(VEL_X, stride, slot)].v = p.velocity.x;
	b.columns[cell(VEL_Y, stride, slot)].v = p.velocity.y;
	b.columns[cell(VEL_Z, stride, slot)].v = p.velocity.z;
	b.columns[cell(AGE, stride, slot)].v = p.age;
	b.columns[cell(LIFETIME, stride, slot)].v = p.lifetime;
	b.columns[cell(PENDING, stride, slot)].v = p.pending;
	const listed = atomicAdd(b.counters[simReadSlot(s)].v, 1);
	b.readList[listed].v = slot;
}

export function simArgsCs(input: SimInput, b: ArgsBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, origin: b.params.origin, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction, lifetime: b.params.lifetime,
		counts: b.params.counts,
		words: b.params.words,
	};
	if (input.id.x != 0) { return; }
	const n = atomicLoad(b.counters[simReadSlot(s)].v);
	b.args[0].v = (n + 63) / 64;
	b.args[1].v = 1;
	b.args[2].v = 1;
}

export function simUpdateCs(input: SimInput, b: UpdateBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, origin: b.params.origin, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction, lifetime: b.params.lifetime,
		counts: b.params.counts,
		words: b.params.words,
	};
	const k = input.id.x;
	const alive = atomicLoad(b.counters[simReadSlot(s)].v);
	if (k >= alive) { return; }
	const slot = b.readList[k].v;
	const stride = simStride(s);
	const loaded: SimParticle = {
		position: vec3f(b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v, b.columns[cell(POS_Z, stride, slot)].v),
		velocity: vec3f(b.columns[cell(VEL_X, stride, slot)].v, b.columns[cell(VEL_Y, stride, slot)].v, b.columns[cell(VEL_Z, stride, slot)].v),
		age: b.columns[cell(AGE, stride, slot)].v,
		lifetime: b.columns[cell(LIFETIME, stride, slot)].v,
		pending: b.columns[cell(PENDING, stride, slot)].v,
	};
	const aged = ageParticle(loaded, s);
	if (isDead(aged)) {
		b.columns[cell(AGE, stride, slot)].v = aged.age;
		const top = atomicAdd(b.counters[COUNT_DEAD].v, 1);
		b.dead[top].v = slot;
		return;
	}
	const p = moveParticle(aged, s);
	b.columns[cell(POS_X, stride, slot)].v = p.position.x;
	b.columns[cell(POS_Y, stride, slot)].v = p.position.y;
	b.columns[cell(POS_Z, stride, slot)].v = p.position.z;
	b.columns[cell(VEL_X, stride, slot)].v = p.velocity.x;
	b.columns[cell(VEL_Y, stride, slot)].v = p.velocity.y;
	b.columns[cell(VEL_Z, stride, slot)].v = p.velocity.z;
	b.columns[cell(AGE, stride, slot)].v = p.age;
	b.columns[cell(PENDING, stride, slot)].v = p.pending;
	const listed = atomicAdd(b.counters[simWriteSlot(s)].v, 1);
	b.writeList[listed].v = slot;
}

export function simFinishCs(input: SimInput, b: FinishBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, origin: b.params.origin, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction, lifetime: b.params.lifetime,
		counts: b.params.counts,
		words: b.params.words,
	};
	if (input.id.x != 0) { return; }
	const dead = atomicLoad(b.counters[COUNT_DEAD].v);
	atomicStore(b.counters[COUNT_DEAD_SNAPSHOT].v, dead);
	atomicStore(b.counters[simReadSlot(s)].v, 0);
	const written = atomicLoad(b.counters[simWriteSlot(s)].v);
	b.args[DRAW_INSTANCES_WORD].v = written;
}

// One Program.Particle instance per slot (position, width, rgba; particleWriter.ms
// writeParticlePoints), a dead or never-born slot a quad of width 0, as Godot's copy writes an
// inactive particle's transform as zero (particles_copy.glsl @e7cfa29).
export struct PointParams {
	// x the columns' stride, y the capacity, z the width.
	shape: Vec4f;
	color: Vec4f;
}

export struct Instance {
	v: Vec4f;
}

export struct PointBindings {
	@binding(0) params: PointParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read_write) instances: Instance[];
}

export function simPointsCs(input: SimInput, b: PointBindings): void {
	const slot = input.id.x;
	if (slot >= vec2u(vec2i(b.params.shape.y as int32, 0)).x) { return; }
	const stride = vec2u(vec2i(b.params.shape.x as int32, 0)).x;
	const lifetime = b.columns[cell(LIFETIME, stride, slot)].v;
	const live = lifetime > 0.0 && b.columns[cell(AGE, stride, slot)].v <= lifetime;
	b.instances[slot * 2].v = vec4f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v, live ? b.params.shape.z : 0.0,
	);
	b.instances[slot * 2 + 1].v = b.params.color;
}

shaderCompute(simInitProgram, simInitCs, [64, 1, 1]);
shaderCompute(simArgsProgram, simArgsCs, [1, 1, 1]);
shaderCompute(simUpdateProgram, simUpdateCs, [64, 1, 1]);
shaderCompute(simFinishProgram, simFinishCs, [1, 1, 1]);
shaderCompute(simPointsProgram, simPointsCs, [64, 1, 1]);

export struct GpuSimState {
	buffers: uint32[SLOTS];
	listA: uint32;
	listB: uint32;
	capacity: int32;
	stride: int32;
	spawned: uint32;
	// 0 when this step reads list A and writes list B, 1 the other way round.
	parity: int32;
}

export function create(this typeof GpuSimState, capacity: int32): GpuSimState {
	const stride = columnStride(capacity);
	let columns: Vec<float32> = [];
	columns.length = PARTICLE_COLUMNS * stride;
	let dead: Vec<uint32> = [];
	for (let i = 0; i < capacity; i++) { dead.push(i as uint32); }
	let zeros: Vec<uint32> = [];
	zeros.length = capacity;
	const counters: uint32[4] = [capacity as uint32, 0, 0, capacity as uint32];
	const args: uint32[ARGS_WORDS] = [0, 1, 1, 0, QUAD_INDICES, 0, 0, 0, 0];
	let buffers: uint32[SLOTS] = [0, 0, 0, 0, 0, 0, 0];
	buffers[SLOT_COLUMNS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, columns[0..columns.length]);
	buffers[SLOT_SEEDS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..zeros.length]);
	buffers[SLOT_DEAD] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, dead[0..dead.length]);
	buffers[SLOT_COUNTERS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, counters[0..4]);
	buffers[SLOT_ARGS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, args[0..ARGS_WORDS]);
	const listA = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_VERTEX, zeros[0..zeros.length]);
	const listB = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_VERTEX, zeros[0..zeros.length]);
	return { buffers, listA, listB, capacity, stride, spawned: 0, parity: 0 };
}

export function destroy(this sim: GpuSimState): void {
	for (let i = 0; i < SLOTS; i++) {
		if (i != SLOT_READ && i != SLOT_WRITE && sim.buffers[i] != 0) { doorDestroyBuffer(sim.buffers[i]); }
	}
	doorDestroyBuffer(sim.listA);
	doorDestroyBuffer(sim.listB);
}

// The alive list the last step wrote, and the counter that holds its length.
export function aliveList(this sim: GpuSimState): uint32 {
	return sim.parity == 0 ? sim.listA : sim.listB;
}

export function aliveCounter(this sim: GpuSimState): int32 {
	return sim.parity == 0 ? COUNT_LIST_A : COUNT_LIST_B;
}

export function columnsBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_COLUMNS]; }
export function seedsBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_SEEDS]; }
export function countersBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_COUNTERS]; }
export function deadBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_DEAD]; }
// Draw with doorDrawIndirect(sim.drawRecord(), DRAW_RECORD_OFFSET, 1) after the step's compute pass.
export function drawRecord(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_ARGS]; }

function run(program: int32, params: SimParams, resources: Readonly<Span<uint32>>): void {
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(resources, [], [], []);
	applyComputeUniformsOf(0, [params][0..1]);
}

// One step of `step`'s spawns and every live particle, recorded into the frame's encoder.
export function stepGpu(ref sim: GpuSimState, step: SimStep): void {
	const readA = sim.parity == 0;
	const s: SimParams = simParams(
		step, sim.stride as uint32, sim.capacity as uint32, sim.spawned,
		(readA ? COUNT_LIST_A : COUNT_LIST_B) as uint32,
	);
	let resources = sim.buffers;
	resources[SLOT_READ] = readA ? sim.listA : sim.listB;
	resources[SLOT_WRITE] = readA ? sim.listB : sim.listA;
	beginComputePass();
	if (step.spawnCount > 0) {
		run(simInitProgram, s, resources[0..SLOTS]);
		computeDispatch(((step.spawnCount as int32) + SIM_WORKGROUP - 1) / SIM_WORKGROUP, 1, 1);
	}
	run(simArgsProgram, s, resources[0..SLOTS]);
	computeDispatch(1, 1, 1);
	run(simUpdateProgram, s, resources[0..SLOTS]);
	computeDispatchIndirect(sim.buffers[SLOT_ARGS], 0);
	run(simFinishProgram, s, resources[0..SLOTS]);
	computeDispatch(1, 1, 1);
	endComputePass();
	sim.spawned = sim.spawned + step.spawnCount;
	sim.parity = readA ? 1 : 0;
}

// Writes every slot as a Program.Particle instance into `instances` (2 * capacity vec4), `width`
// wide and coloured `color`, in its own compute pass after the step.
export function writePointsGpu(sim: GpuSimState, instances: uint32, width: float32, color: Vec4f): void {
	const params: PointParams = {
		shape: vec4f(sim.stride as float32, sim.capacity as float32, width, 0.0),
		color,
	};
	beginComputePass();
	applyComputePipeline(computePipelineFor(simPointsProgram) as uint32);
	applyComputeResources([sim.buffers[SLOT_COLUMNS], instances][0..2], [], [], []);
	applyComputeUniformsOf(0, [params][0..1]);
	computeDispatch((sim.capacity + SIM_WORKGROUP - 1) / SIM_WORKGROUP, 1, 1);
	endComputePass();
}
