// The GPU target of the block executor (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md). State stays on the GPU and nothing is read back: T0's column buffer, Unity's
// dead stack popped by Init up to a snapshot of its count (VFXInit.template:117-121,186-189
// @09e812d) and pushed by Update (VFXUpdate.template:119-123), and hanabi's two alive lists,
// Update walking one by an indirect dispatch and appending survivors to the other
// (vfx_update.wesl:171-189 @e5d3279). A step is four dispatches in one compute pass:
// init, args (the read list's count into the update's workgroups), update, finish (snapshot the
// dead count, empty the list the next step writes, and set the draw's instance count to the alive
// list's length, so the draw reads the count where the GPU wrote it, as Unity's output does).

import { Counter, StepBindings } from "./stepBindings";
import { ModuleValues, modulesOf, movesOf, sheetFrameOf, speedValuesOf, startOf, tintOf } from "./moduleValues";
import {
	SimParams, SimParticle, SimStep, StartValues, Word, ageParticle, emitted, inheriting, initParticle, isDead,
	moveParticle, particleStep, rotationSign, simParams, simReadSlot, simSpawnCount, simStride, simWriteSlot,
	spawnBase, spawnPlace, spawnSeed, turned,
} from "./simBlocks";
import {
	AGE, BIRTH_CARRY, COLOR_A, COLOR_B, COLOR_G, COLOR_R, CUSTOM1_X, EVENT_ROWS, FRAME, LIFETIME, MOVE_X, MOVE_Y, MOVE_Z,
	PARTICLE_COLUMNS, PENDING, POS_X, POS_Y, POS_Z, RIBBON, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y, SIZE_Z, START_A,
	START_B, START_G, START_R, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z, columnStride,
} from "./columns";
import { SimCurves } from "./simTables";
import { ColliderTable, DepthRows } from "./collisionBlock";
import { FieldTable } from "./fieldBlock";
import { SHAPE_FIELD, SHAPE_MESH, ShapeRows, ShapeSpot, shapeSpot } from "./shapeBlock";
import { EmitterRows, SPAWN_TABLE_RUNS, SpawnInstant, SpawnRun, SpawnTable, runInstant, spawnTable } from "./spawnRun";
import { shaderCompute } from "../shader/program";
import {
	Vec3f, Vec3u, access, atomicAdd, atomicLoad, atomicStore, atomicSub, binding, builtin, max, min, saturate, sqrt,
	vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
import {
	DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, DOOR_BUFFER_VERTEX, doorDestroyBuffer, doorMakeBuffer, doorMakeBufferOf,
} from "../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass, computeDispatch,
	computeDispatchIndirect, computePipelineFor, endComputePass,
} from "../gpu/doorCompute.ms";

export const SIM_WORKGROUP: int32 = 64;

// The counters buffer: the dead stack's height, the two alive lists' lengths, and the dead
// height Init may pop down to this step.
export const COUNT_DEAD: int32 = 0;
export const COUNT_LIST_A: int32 = 1;
export const COUNT_LIST_B: int32 = 2;
export const COUNT_DEAD_SNAPSHOT: int32 = 3;
// The events the step recorded, and the children its parents' events ask it to bear.
export const COUNT_EVENTS: int32 = 4;
export const COUNT_BIRTHS: int32 = 5;
// The particles born so far of a system whose parents' events bear them.
export const COUNT_BORN: int32 = 6;
export const COUNTERS: int32 = 7;

// What a step records for sub-emitters, one bit a kind, and an event's kind: a Birth event is one
// particle's step, EVENT_BORN when it was born in it.
export const WANTS_BIRTH: int32 = 1;
export const WANTS_COLLISION: int32 = 2;
export const WANTS_DEATH: int32 = 4;
export const EVENT_BIRTH: float32 = 0.0;
export const EVENT_BORN: float32 = 1.0;
export const EVENT_COLLISION: float32 = 2.0;
export const EVENT_DEATH: float32 = 3.0;
// A child to bear: (place, age), colour, (size factor, lifetime factor), (rotation, its index among
// the event's children), (the parent's velocity, how many those are); its seed is a word of its own.
export const BIRTH_ROWS: int32 = 5;

// The args buffer: the update's three dispatch words, then from byte DRAW_RECORD_OFFSET the
// indexed indirect draw record of one quad per alive particle (index count, instance count, first
// index, base vertex, first instance), then the dispatches over the alive list the step wrote, one
// group per 64 particles and one per SORT_BLOCK, at least one of each so an emptied system still
// writes its draw's count, then the dispatches over its events and its births.
export const QUAD_INDICES: uint32 = 6;
export const DRAW_RECORD_OFFSET: int64 = 16;
export const ALIVE_ARGS_OFFSET: int64 = 36;
export const SORT_ARGS_OFFSET: int64 = 48;
export const SORT_BLOCK: int32 = 1024;
const DRAW_INSTANCES_WORD: int32 = 5;
const ALIVE_WORD: int32 = 9;
const SORT_WORD: int32 = 12;
export const EVENT_ARGS_OFFSET: int64 = 60;
export const BIRTH_ARGS_OFFSET: int64 = 72;
const EVENT_WORD: int32 = 15;
const BIRTH_WORD: int32 = 18;
export const ARGS_WORDS: int32 = 21;

// The colliders of the trigger a particle was in, one bit each: customData, whose columns these are,
// keeps a system on the CPU.
export const INSIDE: int32 = CUSTOM1_X;

// Storage slots, the same in every kernel that binds them.
const SLOT_COLUMNS: int32 = 0;
const SLOT_SEEDS: int32 = 1;
const SLOT_DEAD: int32 = 2;
const SLOT_COUNTERS: int32 = 3;
const SLOT_READ: int32 = 4;
const SLOT_WRITE: int32 = 5;
const SLOT_ARGS: int32 = 6;
const SLOT_EVENTS: int32 = 7;
const SLOT_BIRTHS: int32 = 8;
const SLOT_BIRTH_SEEDS: int32 = 9;
const SLOTS: int32 = 10;
const SLOT_VECTOR_FIELD: int32 = 11;
const SLOT_PATCHES: int32 = 14;
const BOUND_SLOTS: int32 = 15;

export struct SimInput {
	@builtin(globalInvocationId) id: Vec3u;
}

export struct ArgsBindings {
	@binding(0) params: SimParams;
	@binding(3) @access(read_write) counters: Counter[];
	@binding(6) @access(read_write) args: Word[];
}

export struct FinishBindings {
	@binding(0) params: SimParams;
	@binding(3) @access(read_write) counters: Counter[];
	@binding(6) @access(read_write) args: Word[];
}

export function cell(column: int32, stride: uint32, slot: uint32): uint32 {
	return vec2u(vec2i(column, 0)).x * stride + slot;
}

// Fills `slot` with a newborn, the system's `number`-th from 1, and lists it among the particles this step updates; answers its place.
function storeBorn(
	b: StepBindings, s: SimParams, slot: uint32, seed: uint32, number: uint32, p: SimParticle, start: StartValues,
): uint32 {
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
	b.columns[cell(START_SIZE_X, stride, slot)].v = start.size.x;
	b.columns[cell(START_SIZE_Y, stride, slot)].v = start.size.y;
	b.columns[cell(START_SIZE_Z, stride, slot)].v = start.size.z;
	b.columns[cell(ROT_X, stride, slot)].v = start.rotation.x;
	b.columns[cell(ROT_Y, stride, slot)].v = start.rotation.y;
	b.columns[cell(ROT_Z, stride, slot)].v = start.rotation.z;
	b.columns[cell(START_R, stride, slot)].v = start.color.x;
	b.columns[cell(START_G, stride, slot)].v = start.color.y;
	b.columns[cell(START_B, stride, slot)].v = start.color.z;
	b.columns[cell(START_A, stride, slot)].v = start.color.w;
	b.columns[cell(SIZE_X, stride, slot)].v = start.size.x;
	b.columns[cell(SIZE_Y, stride, slot)].v = start.size.y;
	b.columns[cell(SIZE_Z, stride, slot)].v = start.size.z;
	b.columns[cell(COLOR_R, stride, slot)].v = start.color.x;
	b.columns[cell(COLOR_G, stride, slot)].v = start.color.y;
	b.columns[cell(COLOR_B, stride, slot)].v = start.color.z;
	b.columns[cell(COLOR_A, stride, slot)].v = start.color.w;
	if (s.start.x > 0.0) {
		b.columns[cell(BIRTH_CARRY, stride, slot)].v = 0.0;
		b.columns[cell(BIRTH_CARRY + 1, stride, slot)].v = 0.0;
	}
	b.columns[cell(INSIDE, stride, slot)].v = 0.0;
	if (s.start.y > 0.0) {
		b.columns[cell(RIBBON, stride, slot)].v = (number % vec2u(vec2i(s.start.y as int32, 0)).x) as float32;
	}
	const listed = atomicAdd(b.counters[simReadSlot(s)].v, 1);
	b.readList[listed].v = slot;
	return listed;
}

// Whether the k-th spawn of the dispatch is asked for and finds a free slot.
export function spawns(b: StepBindings, s: SimParams, k: uint32): boolean {
	const free = atomicLoad(b.counters[COUNT_DEAD_SNAPSHOT].v);
	return k < simSpawnCount(s) && (k as float32) + b.table.batch.z < (free as float32);
}

export function shapeAsked(b: StepBindings): ShapeRows {
	return {
		kind: b.table.kind, cone: b.table.cone, modes: b.table.modes, blend: b.table.blend,
		toX: b.table.shapeX, toY: b.table.shapeY, toZ: b.table.shapeZ,
	};
}

// Bears the k-th spawn of the dispatch: from the shape's own numbers, or at `spot` when it stands on what the
// app placed, moved by the emitter unless that lies in the simulation's space. Answers its place in the list.
export function bear(b: StepBindings, s: SimParams, k: uint32, shape: ShapeRows, spot: ShapeSpot): uint32 {
	const place = k as float32;
	let at: int32 = 0;
	for (let i = 1; i < SPAWN_TABLE_RUNS; i++) {
		if ((i as float32) < b.table.batch.x && place >= b.table.runs[i * 3 + 2].z) { at = i; }
	}
	const run: SpawnRun = {
		due: b.table.runs[at * 3], cycle: b.table.runs[at * 3 + 1], place: b.table.runs[at * 3 + 2],
	};
	const top = atomicSub(b.counters[COUNT_DEAD].v, 1);
	const slot = b.dead[top - 1].v;
	const seed = spawnSeed(s, k);
	const born = runInstant(run, place - run.place.z);
	const timers = b.table.timers;
	const start = startOf(b, s, seed, born.cycleN);
	let emitter: EmitterRows = {
		toX: b.table.toX, toY: b.table.toY, toZ: b.table.toZ, velocity: b.table.velocity,
		timers: vec4f(timers.x, start.arcSpeed, timers.z, start.radiusSpeed),
	};
	let from: ShapeSpot = spot;
	if (shape.kind.x < SHAPE_MESH) { from = shapeSpot(shape, seed, spawnPlace(emitter, run, born, place - run.place.z)); }
	if (shape.kind.x >= SHAPE_FIELD) {
		emitter = {
			toX: vec4f(1.0, 0.0, 0.0, 0.0), toY: vec4f(0.0, 1.0, 0.0, 0.0), toZ: vec4f(0.0, 0.0, 1.0, 0.0),
			velocity: vec4f(0.0, 0.0, 0.0, 0.0), timers: emitter.timers,
		};
	}
	const p = inheriting(emitted(emitter, from, born, start), s.emitter.xyz, start.inherit);
	return storeBorn(b, s, slot, seed, spawnBase(s) + k + 1, p, start);
}

export function simInitCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	const k = input.id.x;
	if (!spawns(b, s, k)) { return; }
	const nowhere: ShapeSpot = { position: vec3f(0.0, 0.0, 0.0), direction: vec3f(0.0, 0.0, 1.0) };
	const _listed = bear(b, s, k, shapeAsked(b), nowhere);
}

// Bears the k-th child a parent's event asked for (gpuEvents.ms), T0's spawnFromEvent: in place of the
// emitter stands the event, unturned in a local system, and what it inherits scales the start values.
export function simBirthCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	const k = input.id.x;
	const free = atomicLoad(b.counters[COUNT_DEAD_SNAPSHOT].v);
	const asked = atomicLoad(b.counters[COUNT_BIRTHS].v);
	if (k >= asked || k >= free) { return; }
	const at = k * 5;
	const place = b.births[at].v;
	const color = b.births[at + 1].v;
	const size = b.births[at + 2].v;
	const rotation = b.births[at + 3].v;
	const velocity = b.births[at + 4].v;
	const seed = b.birthSeeds[k].v;
	const top = atomicSub(b.counters[COUNT_DEAD].v, 1);
	const slot = b.dead[top - 1].v;
	const run: SpawnRun = {
		due: vec4f(0.0, 0.0, 0.0, 0.0), cycle: vec4f(velocity.w, 0.0, 0.0, 0.0), place: vec4f(0.0, velocity.w, 0.0, 0.0),
	};
	const shape: ShapeRows = {
		kind: b.table.kind, cone: b.table.cone, modes: b.table.modes, blend: b.table.blend,
		toX: b.table.shapeX, toY: b.table.shapeY, toZ: b.table.shapeZ,
	};
	const emitter: EmitterRows = {
		toX: vec4f(b.table.toX.xyz, place.x), toY: vec4f(b.table.toY.xyz, place.y), toZ: vec4f(b.table.toZ.xyz, place.z),
		velocity: vec4f(0.0, 0.0, 0.0, 0.0), timers: vec4f(0.0, 0.0, 0.0, 0.0),
	};
	const born: SpawnInstant = { age: place.w, cycleN: 0.0 };
	let start = startOf(b, s, seed, 0.0);
	start.lifetime = start.lifetime * size.w;
	start.size = vec3f(start.size.x * size.x, start.size.y * size.y, start.size.z * size.z);
	start.rotation = start.rotation + rotation.xyz;
	start.color = start.color * color;
	const before = atomicAdd(b.counters[COUNT_BORN].v, 1);
	const _listed = storeBorn(b, s, slot, seed, before + 1, inheriting(
		initParticle(emitter, shape, run, born, start, seed, rotation.w), velocity.xyz, start.inherit,
	), start);
}

// The dispatch over the children asked of this system since its last step.
export function simBirthArgsCs(input: SimInput, b: ArgsBindings): void {
	if (input.id.x != 0) { return; }
	const asked = atomicLoad(b.counters[COUNT_BIRTHS].v);
	b.args[BIRTH_WORD].v = (min(asked, vec2u(vec2i(b.params.counts.y as int32, 0)).x) + 63) / 64;
}

export function simArgsCs(input: SimInput, b: ArgsBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	if (input.id.x != 0) { return; }
	const n = atomicLoad(b.counters[simReadSlot(s)].v);
	b.args[0].v = (n + 63) / 64;
	b.args[1].v = 1;
	b.args[2].v = 1;
	atomicStore(b.counters[COUNT_EVENTS].v, 0);
	atomicStore(b.counters[COUNT_BIRTHS].v, 0);
}

// What a particle met in the step, for the event it records.
export struct Struck {
	met: boolean;
	at: Vec3f;
	normal: Vec3f;
	// The seconds of the step left after it.
	left: float32;
}

// Records the particle's events, then keeps it with its looks at its new age and speed, or gives its
// slot back when it is `dead`; answers its place in the list it joins.
export function kept(
	b: StepBindings, s: SimParams, slot: uint32, seed: uint32, aged: SimParticle, p: SimParticle, values: ModuleValues,
	struck: Struck, dead: boolean, dt: float32,
): uint32 {
	const wants = vec2u(vec2i(s.start.x as int32, 0)).x;
	const stride = simStride(s);
	const tN = saturate(aged.age / aged.lifetime);
	const noise = values.noise;
	if (wants > 0) {
		for (let i = 0; i < 3; i++) {
			let kind: float32 = aged.pending >= 0.0 ? EVENT_BORN : EVENT_BIRTH;
			let recorded: boolean = wants % 2 == 1;
			if (i == 1) {
				kind = EVENT_COLLISION;
				recorded = wants / 2 % 2 == 1 && struck.met;
			}
			if (i == 2) {
				kind = EVENT_DEATH;
				recorded = dead;
			}
			if (recorded) {
				const before = atomicAdd(b.counters[COUNT_EVENTS].v, 1);
				const n = before * 7;
				let from: Vec3f = aged.position;
				let to: Vec3f = p.position;
				let left: float32 = dt;
				let aged01: float32 = tN;
				if (i == 1) {
					from = struck.at;
					to = struck.at;
					left = struck.left;
					aged01 = saturate(p.age / p.lifetime);
				}
				if (i == 2) {
					from = p.position;
					left = 0.0;
					aged01 = 1.0;
				}
				b.events[n].v = vec4f(from.x, from.y, from.z, left);
				b.events[n + 1].v = vec4f(to.x, to.y, to.z, aged01);
				b.events[n + 2].v = vec4f(p.velocity.x, p.velocity.y, p.velocity.z, kind);
				b.events[n + 3].v = vec4f(
					b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
					b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
				);
				b.events[n + 4].v = vec4f(
					b.columns[cell(SIZE_X, stride, slot)].v, b.columns[cell(SIZE_Y, stride, slot)].v,
					b.columns[cell(SIZE_Z, stride, slot)].v, slot as float32,
				);
				b.events[n + 5].v = vec4f(
					b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v,
					b.columns[cell(ROT_Z, stride, slot)].v, (seed % 65536) as float32,
				);
				b.events[n + 6].v = vec4f(struck.normal.x, struck.normal.y, struck.normal.z, (seed / 65536) as float32);
			}
		}
	}
	if (dead) {
		b.columns[cell(AGE, stride, slot)].v = aged.age;
		const top = atomicAdd(b.counters[COUNT_DEAD].v, 1);
		b.dead[top].v = slot;
		return top;
	}
	b.columns[cell(POS_X, stride, slot)].v = p.position.x;
	b.columns[cell(POS_Y, stride, slot)].v = p.position.y;
	b.columns[cell(POS_Z, stride, slot)].v = p.position.z;
	b.columns[cell(VEL_X, stride, slot)].v = p.velocity.x;
	b.columns[cell(VEL_Y, stride, slot)].v = p.velocity.y;
	b.columns[cell(VEL_Z, stride, slot)].v = p.velocity.z;
	b.columns[cell(AGE, stride, slot)].v = p.age;
	b.columns[cell(PENDING, stride, slot)].v = p.pending;
	if (s.speedLooks.z == 1.0) {
		b.columns[cell(MOVE_X, stride, slot)].v = p.move.x;
		b.columns[cell(MOVE_Y, stride, slot)].v = p.move.y;
		b.columns[cell(MOVE_Z, stride, slot)].v = p.move.z;
	}
	const speed = sqrt(p.move.x * p.move.x + p.move.y * p.move.y + p.move.z * p.move.z);
	const fast = speedValuesOf(b, s, seed, speed);
	if (s.modules.x >= 0.0 || s.modules.y >= 0.0 || s.modules.z >= 0.0) {
		const from = vec3f(b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v, b.columns[cell(ROT_Z, stride, slot)].v);
		const spin = vec3f(
			values.spin.x + fast.spin.x, values.spin.y + fast.spin.y,
			noise.spin + values.spin.z + fast.spin.z,
		);
		const angles = turned(from, spin, rotationSign(seed, s.speedLooks.w), dt);
		b.columns[cell(ROT_X, stride, slot)].v = angles.x;
		b.columns[cell(ROT_Y, stride, slot)].v = angles.y;
		b.columns[cell(ROT_Z, stride, slot)].v = angles.z;
	}
	if (s.modules.w >= 0.0) {
		b.columns[cell(FRAME, stride, slot)].v = sheetFrameOf(b, s, seed, values, p.age, speed);
	}
	if (s.looks.x >= 0.0 || s.speedLooks.x >= 0.0 || s.modules.x >= 0.0) {
		b.columns[cell(SIZE_X, stride, slot)].v =
			b.columns[cell(START_SIZE_X, stride, slot)].v * values.size.x * fast.size.x * noise.size;
		b.columns[cell(SIZE_Y, stride, slot)].v =
			b.columns[cell(START_SIZE_Y, stride, slot)].v * values.size.y * fast.size.y * noise.size;
		b.columns[cell(SIZE_Z, stride, slot)].v =
			b.columns[cell(START_SIZE_Z, stride, slot)].v * values.size.z * fast.size.z * noise.size;
	}
	if (s.looks.w >= 0.0 || s.speedLooks.y >= 0.0) {
		const c = tintOf(b, s, seed, tN, speed);
		b.columns[cell(COLOR_R, stride, slot)].v = b.columns[cell(START_R, stride, slot)].v * c.x;
		b.columns[cell(COLOR_G, stride, slot)].v = b.columns[cell(START_G, stride, slot)].v * c.y;
		b.columns[cell(COLOR_B, stride, slot)].v = b.columns[cell(START_B, stride, slot)].v * c.z;
		b.columns[cell(COLOR_A, stride, slot)].v = b.columns[cell(START_A, stride, slot)].v * c.w;
	}
	const listed = atomicAdd(b.counters[simWriteSlot(s)].v, 1);
	b.writeList[listed].v = slot;
	return listed;
}

export function simUpdateCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	const k = input.id.x;
	const alive = atomicLoad(b.counters[simReadSlot(s)].v);
	if (k >= alive) { return; }
	const slot = b.readList[k].v;
	const stride = simStride(s);
	const loaded: SimParticle = {
		position: vec3f(b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v, b.columns[cell(POS_Z, stride, slot)].v),
		velocity: vec3f(b.columns[cell(VEL_X, stride, slot)].v, b.columns[cell(VEL_Y, stride, slot)].v, b.columns[cell(VEL_Z, stride, slot)].v),
		move: vec3f(0.0, 0.0, 0.0),
		age: b.columns[cell(AGE, stride, slot)].v,
		lifetime: b.columns[cell(LIFETIME, stride, slot)].v,
		pending: b.columns[cell(PENDING, stride, slot)].v,
	};
	const aged = ageParticle(loaded, s);
	const wants = vec2u(vec2i(s.start.x as int32, 0)).x;
	const dead = isDead(aged);
	if (dead && wants < 4) {
		b.columns[cell(AGE, stride, slot)].v = aged.age;
		const top = atomicAdd(b.counters[COUNT_DEAD].v, 1);
		b.dead[top].v = slot;
		return;
	}
	const seed = b.seeds[slot].v;
	const dt = particleStep(aged, s);
	const values = modulesOf(b, s, seed, aged, saturate(aged.age / aged.lifetime));
	let width: float32 = 0.0;
	if (s.motion.w >= 0.0) { width = b.columns[cell(SIZE_X, stride, slot)].v; }
	const p = moveParticle(aged, s, movesOf(b, s, aged, values, width, dt));
	const struck: Struck = { met: false, at: p.position, normal: vec3f(0.0, 1.0, 0.0), left: 0.0 };
	const _listed = kept(b, s, slot, seed, aged, p, values, struck, dead, dt);
}

export function simFinishCs(input: SimInput, b: FinishBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	if (input.id.x != 0) { return; }
	const dead = atomicLoad(b.counters[COUNT_DEAD].v);
	atomicStore(b.counters[COUNT_DEAD_SNAPSHOT].v, dead);
	atomicStore(b.counters[simReadSlot(s)].v, 0);
	const written = atomicLoad(b.counters[simWriteSlot(s)].v);
	b.args[DRAW_INSTANCES_WORD].v = written;
	b.args[ALIVE_WORD].v = max(1, (written + 63) / 64);
	b.args[SORT_WORD].v = max(1, (written + 1023) / 1024);
	const events = atomicLoad(b.counters[COUNT_EVENTS].v);
	b.args[EVENT_WORD].v = (events + 63) / 64;
}

shaderCompute(simInitProgram, simInitCs, [64, 1, 1]);
shaderCompute(simBirthProgram, simBirthCs, [64, 1, 1]);
shaderCompute(simBirthArgsProgram, simBirthArgsCs, [1, 1, 1]);
shaderCompute(simArgsProgram, simArgsCs, [1, 1, 1]);
shaderCompute(simUpdateProgram, simUpdateCs, [64, 1, 1]);
shaderCompute(simFinishProgram, simFinishCs, [1, 1, 1]);

export struct GpuSimState {
	buffers: uint32[SLOTS];
	listA: uint32;
	listB: uint32;
	capacity: int32;
	stride: int32;
	spawned: uint32;
	// 0 when this step reads list A and writes list B, 1 the other way round.
	parity: int32;
	// Whether parents' events bear its particles (gpuEvents.ms).
	bears: boolean;
}

// `events` is SimStep.events, the kinds the steps record, each with room for every particle, and
// `bears` whether another system's events bear particles here.
export function create(
	this typeof GpuSimState, capacity: int32, events: int32 = 0, bears: boolean = false,
): GpuSimState {
	const stride = columnStride(capacity);
	let columns: Vec<float32> = [];
	columns.length = PARTICLE_COLUMNS * stride;
	let dead: Vec<uint32> = [];
	for (let i = 0; i < capacity; i++) { dead.push(i as uint32); }
	let zeros: Vec<uint32> = [];
	zeros.length = capacity;
	const counters: uint32[COUNTERS] = [capacity as uint32, 0, 0, capacity as uint32, 0, 0, 0];
	const args: uint32[ARGS_WORDS] = [0, 1, 1, 0, QUAD_INDICES, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1, 1];
	let kinds: int32 = 0;
	for (let bits = events; bits > 0; bits = bits / 2) { kinds = kinds + bits % 2; }
	const rows: int64 = 16;
	let buffers: uint32[SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
	// A kernel binds every buffer it names, so a system without events holds one row of them.
	buffers[SLOT_EVENTS] = doorMakeBuffer(
		DOOR_BUFFER_STORAGE, [], rows * (kinds > 0 ? (capacity as int64) * kinds * EVENT_ROWS : 1),
	);
	if (bears) {
		buffers[SLOT_BIRTHS] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], rows * capacity * BIRTH_ROWS);
		buffers[SLOT_BIRTH_SEEDS] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (capacity as int64) * 4);
	}
	buffers[SLOT_COLUMNS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, columns[0..columns.length]);
	buffers[SLOT_SEEDS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..zeros.length]);
	buffers[SLOT_DEAD] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, dead[0..dead.length]);
	buffers[SLOT_COUNTERS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, counters[0..COUNTERS]);
	buffers[SLOT_ARGS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, args[0..ARGS_WORDS]);
	const listA = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_VERTEX, zeros[0..zeros.length]);
	const listB = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_VERTEX, zeros[0..zeros.length]);
	return { buffers, listA, listB, capacity, stride, spawned: 0, parity: 0, bears };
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
export function eventsBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_EVENTS]; }
export function birthsBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_BIRTHS]; }
export function birthSeedsBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_BIRTH_SEEDS]; }
export function deadBuffer(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_DEAD]; }
// Draw with doorDrawIndirect(sim.drawRecord(), DRAW_RECORD_OFFSET, 1) after the step's compute pass.
export function drawRecord(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_ARGS]; }

// Dispatch indirectly from ALIVE_ARGS_OFFSET or SORT_ARGS_OFFSET of it, in a later compute pass.
export function aliveArgs(this sim: GpuSimState): uint32 { return sim.buffers[SLOT_ARGS]; }

function run(program: int32, params: SimParams, resources: Readonly<Span<uint32>>): void {
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(resources, [], [], []);
	applyComputeUniformsOf(0, [params][0..1]);
}

// The update another module gives a system in place of simUpdateProgram, and what it binds beside a
// step's buffers.
export struct GpuUpdate {
	// -1 keeps simUpdateProgram, or simInitProgram.
	program: int32;
	init: int32;
	patches: uint32;
	colliders: ColliderTable;
	fields: FieldTable;
	view: DepthRows;
	vectorField: uint32;
	distanceField: uint32;
	sceneDepth: uint32;
	repeats: uint32;
	held: uint32;
}

// A step apart from the system that takes it: what its dispatches bind and count, so the dispatches of
// several systems may be recorded in turns (gpuTurns.ms).
export struct GpuStepPlan {
	params: SimParams;
	resources: uint32[SLOTS];
	// The parameters and the runs of each init dispatch.
	inits: Vec<SimParams>;
	tables: Vec<SpawnTable>;
	// What the children of events are born by, one table for a system that bears them.
	births: Vec<SpawnTable>;
}

// The dispatches of a step by number, two for children born of events, one per table of spawns, then
// the arguments, the update and the finish.
const PART_BIRTH: int32 = 1;
const PART_INIT: int32 = 2;

export function firstPart(this plan: GpuStepPlan): int32 { return plan.births.length > 0 ? 0 : PART_INIT; }
export function endPart(this plan: GpuStepPlan): int32 { return PART_INIT + (plan.tables.length as int32) + 3; }

// Plans the next step of `sim`, which then stands as if the step had run.
export function planStep(ref sim: GpuSimState, step: SimStep): GpuStepPlan {
	const readA = sim.parity == 0;
	const list: uint32 = (readA ? COUNT_LIST_A : COUNT_LIST_B) as uint32;
	let plan: GpuStepPlan = {
		params: simParams(step, sim.stride as uint32, sim.capacity as uint32, sim.spawned, 0, list),
		resources: sim.buffers, inits: [], tables: [], births: [],
	};
	plan.resources[SLOT_READ] = readA ? sim.listA : sim.listB;
	plan.resources[SLOT_WRITE] = readA ? sim.listB : sim.listA;
	if (sim.bears) { plan.births.push(spawnTable(step.spawns, 0, 0.0)); }
	let before: uint32 = 0;
	for (let first = 0; first < (step.spawns.runs.length as int32); first += SPAWN_TABLE_RUNS) {
		const table: SpawnTable = spawnTable(step.spawns, first, before as float32);
		const count: uint32 = table.batch.y as uint32;
		plan.tables.push(table);
		plan.inits.push(simParams(step, sim.stride as uint32, sim.capacity as uint32, sim.spawned + before, count, list));
		before = before + count;
	}
	sim.spawned = sim.spawned + before;
	sim.parity = readA ? 1 : 0;
	return plan;
}

// `program` with a step's buffers and what the app placed around the system.
function bindPlaced(program: int32, params: SimParams, buffers: uint32[SLOTS], placed: GpuUpdate): void {
	let bound: uint32[BOUND_SLOTS] = [0];
	for (let i = 0; i < SLOTS; i++) { bound[i] = buffers[i]; }
	bound[SLOT_VECTOR_FIELD] = placed.vectorField;
	bound[SLOT_VECTOR_FIELD + 1] = placed.distanceField;
	bound[SLOT_VECTOR_FIELD + 2] = placed.sceneDepth;
	bound[SLOT_PATCHES] = placed.patches;
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(bound[0..BOUND_SLOTS], [], [], [placed.repeats, placed.held][0..2]);
	applyComputeUniformsOf(0, [params][0..1]);
	applyComputeUniformsOf(5, [placed.fields][0..1]);
	applyComputeUniformsOf(6, [placed.view][0..1]);
}

// Records dispatch `part` of `plan`; init reads the start values' curves from `curves.startTables`, the
// update the modules' from `curves.tables`.
export function recordPart(plan: GpuStepPlan, part: int32, curves: SimCurves, update: GpuUpdate | null = null): void {
	const init: int32 = part - PART_INIT;
	const after: int32 = init - (plan.tables.length as int32);
	const args: uint32 = plan.resources[SLOT_ARGS];
	if (init < 0) {
		run(part == PART_BIRTH ? simBirthProgram : simBirthArgsProgram, plan.params, plan.resources[0..SLOTS]);
		if (part != PART_BIRTH) { computeDispatch(1, 1, 1); return; }
		applyComputeUniformsOf(1, [plan.births[0]][0..1]);
		applyComputeUniformsOf(2, [curves.startTables][0..1]);
		computeDispatchIndirect(args, BIRTH_ARGS_OFFSET);
		return;
	}
	if (after < 0) {
		if (update !== null && update.init >= 0) {
			bindPlaced(update.init, plan.inits[init], plan.resources, update);
		} else {
			run(simInitProgram, plan.inits[init], plan.resources[0..SLOTS]);
		}
		applyComputeUniformsOf(1, [plan.tables[init]][0..1]);
		applyComputeUniformsOf(2, [curves.startTables][0..1]);
		computeDispatch(((plan.tables[init].batch.y as int32) + SIM_WORKGROUP - 1) / SIM_WORKGROUP, 1, 1);
		return;
	}
	if (after != 1) {
		run(after == 0 ? simArgsProgram : simFinishProgram, plan.params, plan.resources[0..SLOTS]);
		computeDispatch(1, 1, 1);
		return;
	}
	if (update !== null && update.program >= 0) {
		bindPlaced(update.program, plan.params, plan.resources, update);
		applyComputeUniformsOf(4, [update.colliders][0..1]);
	} else {
		run(simUpdateProgram, plan.params, plan.resources[0..SLOTS]);
	}
	applyComputeUniformsOf(2, [curves.tables][0..1]);
	computeDispatchIndirect(args, 0);
}

// One step of `step`'s spawns and every live particle, recorded into the frame's encoder.
export function stepGpu(ref sim: GpuSimState, step: SimStep, curves: SimCurves, update: GpuUpdate | null = null): void {
	const plan: GpuStepPlan = planStep(sim, step);
	beginComputePass();
	for (let part = plan.firstPart(); part < plan.endPart(); part++) { recordPart(plan, part, curves, update); }
	endComputePass();
}
