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
	Column, DRAW_COLOR, DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, MoveValues, NoisePush, SheetRows, SimParams, SimParticle, SimStep,
	StartValues, Word, ageParticle, dragBySize, emitted, inheriting, initParticle, intoSimulation, isDead, moveParticle, noisePush, orbitVelocity,
	particleStep, rotationSign, sheetFrame, sheetTime, simParams, simReadSlot, simSpawnCount, simStride, simWriteSlot, spawnBase, spawnPlace, spawnSeed,
	turned, within,
} from "./simBlocks";
import { NoiseDrift, noiseField } from "./noise";
import {
	AGE, BIRTH_CARRY, COLOR_A, COLOR_B, COLOR_G, COLOR_R, CUSTOM1_X, FRAME, LIFETIME, MOVE_X, MOVE_Y, MOVE_Z, PARTICLE_COLUMNS, PENDING, POS_X,
	POS_Y, POS_Z, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y,
	SIZE_Z, START_A, START_B, START_G, START_R, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z,
	RIBBON, columnStride,
} from "./columns";
import { GRADIENT_FIXED, keyColorMix, segmentValue } from "./curveRows";
import { mix, unitDraw } from "./curve";
import {
	ASK_CONSTANTS, ASK_HEADER, EACH_STEP, SIM_VALUES, SIM_VALUE_ROWS, SPEED_VALUE_ROW, START_VALUES, START_VALUE_ROWS, SimCurves, SimTables, V_ACCELERATION, V_ARC_SPEED, V_BOUNCE, V_DAMPEN, V_DRAG, V_EXTERNAL, V_FORCE, V_FRAME, V_GRAVITY, V_INFLUENCE, V_INHERIT, V_LIFETIME,
	V_LIFETIME_BY_SPEED, V_LOSS,
	V_LIMIT, V_NOISE_POSITION, V_NOISE_SIZE, V_NOISE_SPIN, V_NOISE_STRENGTH, V_OFFSET, V_ORBITAL, V_RADIAL, V_RADIUS_SPEED, V_REMAP, V_SIZE,
	V_SPEED_SCALE, V_SPEED_SPIN, V_SPIN, V_START_FRAME, V_START_INHERIT, V_START_ROTATION, V_START_SIZE, V_START_SPEED, V_VELOCITY,
} from "./simTables";
import { ColliderTable, DepthRows } from "./collisionBlock";
import { FieldTable } from "./fieldBlock";
import { SHAPE_FIELD, SHAPE_MESH, ShapeRows, ShapeSpot, shapeSpot } from "./shapeBlock";
import { EmitterRows, SPAWN_TABLE_RUNS, SpawnInstant, SpawnRun, SpawnTable, runInstant, spawnTable } from "./spawnRun";
import { shaderCompute } from "../shader/program";
import {
	AtomicU32, Sampler, Texture2d, Texture3d, Vec3f, Vec3u, Vec4f, access, atomicAdd, atomicLoad, atomicStore, atomicSub, binding, builtin, max, min,
	sampleType, saturate, sqrt, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
import { DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, DOOR_BUFFER_VERTEX, doorDestroyBuffer, doorMakeBuffer, doorMakeBufferOf } from "../gpu/doorGpu.ms";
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
// An event's rows, T0's ParticleEvent: (from, seconds left in the step), (position, age fraction),
// (velocity, kind), colour, (size, slot), (rotation, seed's low half), (normal, seed's high half).
export const EVENT_ROWS: int32 = 7;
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

export struct Counter {
	v: AtomicU32;
}

// What init and update bind; a program declares only what its kernel reads.
export struct StepBindings {
	@binding(0) params: SimParams;
	// Init's runs, and the step's curves: the start tables for init, the lifetime tables for update.
	@binding(1) table: SpawnTable;
	@binding(2) tables: SimTables;
	@binding(3) link: LinkParams;
	// What gpuInteract.ms's update reads beside them.
	@binding(4) colliders: ColliderTable;
	@binding(5) fields: FieldTable;
	@binding(6) view: DepthRows;
	@binding(0) @access(read_write) columns: Column[];
	@binding(1) @access(read_write) seeds: Word[];
	@binding(2) @access(read_write) dead: Word[];
	@binding(3) @access(read_write) counters: Counter[];
	@binding(4) @access(read_write) readList: Word[];
	@binding(5) @access(read_write) writeList: Word[];
	@binding(7) @access(read_write) events: Row[];
	@binding(8) @access(read_write) births: Row[];
	@binding(9) @access(read_write) birthSeeds: Word[];
	@binding(10) @access(read_write) childCounters: Counter[];
	@binding(11) vectorField: Texture3d;
	@binding(12) distanceField: Texture3d;
	@binding(13) @sampleType(unfilterable_float) sceneDepth: Texture2d;
	// The mesh a spawn stands on (gpuSpawnOn.ms).
	@binding(14) @access(read) patches: Row[];
	@binding(0) repeats: Sampler;
	@binding(1) held: Sampler;
}

// One sub-emitter of a parent, for the kernel of gpuEvents.ms.
export const LINK_BURSTS: int32 = 8;

export struct LinkParams {
	// x the parent's stride, y the child's capacity, z the EVENT_ kind it waits for, w its Birth link.
	shape: Vec4f;
	// x emitProbability, y the link's number in the effect, z the step's number, w the bursts.
	entry: Vec4f;
	// 1 when the child inherits the colour, size, rotation and what is left of the lifetime.
	inherit: Vec4f;
	// Each burst's count between x and y.
	bursts: Vec4f[LINK_BURSTS];
}

export struct Row {
	v: Vec4f;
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

// The start values of a particle at its birth's cycle time, T0's spawnAt draws.
function startOf(b: StepBindings, s: SimParams, seed: uint32, cycleN: float32): StartValues {
	let v: float32[START_VALUES] = [0.0];
	for (let i = 0; i < START_VALUE_ROWS; i++) {
		const row = b.tables.rows[ASK_CONSTANTS + i];
		v[i * 4] = row.x;
		v[i * 4 + 1] = row.y;
		v[i * 4 + 2] = row.z;
		v[i * 4 + 3] = row.w;
	}
	const asks = b.tables.rows[ASK_HEADER];
	for (let i = asks.x as int32; i < (asks.y as int32); i++) {
		const q = b.tables.rows[i];
		const to = q.y as int32;
		const value = asked(b, q, seed, seed, vec3f(cycleN, s.emitter.w, 0.0));
		v[to] = value;
		if (givesAll(q)) {
			v[to + 1] = value;
			v[to + 2] = value;
		}
	}
	const sign: float32 = s.start.w >= 0.0 ? rotationSign(seed, s.speedLooks.w) : 0.0;
	return {
		lifetime: v[V_LIFETIME] * v[V_LIFETIME_BY_SPEED],
		inherit: v[V_START_INHERIT],
		speed: v[V_START_SPEED],
		size: vec3f(max(0.0, v[V_START_SIZE]), max(0.0, v[V_START_SIZE + 1]), max(0.0, v[V_START_SIZE + 2])),
		rotation: vec3f(v[V_START_ROTATION] * sign, v[V_START_ROTATION + 1] * sign, v[V_START_ROTATION + 2] * sign),
		arcSpeed: v[V_ARC_SPEED],
		radiusSpeed: v[V_RADIUS_SPEED],
		color: tableMinMaxGradient(b, s.start.z as int32, cycleN, unitDraw(seed, DRAW_COLOR)),
	};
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

// The tables of simTables.ms, read as curve.ms evaluates T0's compiled curves and gradients, row
// for row.
function tableCurve(b: StepBindings, at: int32, t: float32): float32 {
	const head = b.tables.rows[at];
	if (!(t > head.x)) { return head.y; }
	if (!(t < head.z)) { return head.w; }
	const n = b.tables.rows[at + 1].x as int32;
	let i: int32 = 0;
	while (i + 1 < n && b.tables.rows[at + 5 + i * 3].x <= t) { i = i + 1; }
	const k = at + 2 + i * 3;
	return segmentValue(b.tables.rows[k], b.tables.rows[k + 1], b.tables.rows[k + 2], t);
}

// MinMaxCurve.Evaluate (curve.ms) over CurveMode's numbers.
export function tableMinMaxCurve(b: StepBindings, at: int32, t: float32, r: float32): float32 {
	const head = b.tables.rows[at];
	if (head.x == 0.0) { return head.y; }
	if (head.x == 3.0) { return head.z + (head.y - head.z) * r; }
	let high: float32 = 0.0;
	let low: float32 = 0.0;
	const curves: int32 = head.x == 1.0 ? 1 : 2;
	for (let i = 0; i < curves; i++) {
		const v = tableCurve(b, i == 0 ? at + 1 : head.w as int32, t);
		if (i == 0) { high = v; } else { low = v; }
	}
	if (head.x == 1.0) { return high * head.y; }
	return (low + (high - low) * r) * head.y;
}

function tableGradient(b: StepBindings, at: int32, t: float32): Vec4f {
	const head = b.tables.rows[at];
	const colors = head.x as int32;
	let rgb = vec3f(1.0, 1.0, 1.0);
	if (colors > 0) {
		const first = b.tables.rows[at + 1];
		rgb = first.xyz;
		if (t > first.w) {
			rgb = b.tables.rows[at + colors].xyz;
			for (let i = 1; i < colors; i++) {
				const right = b.tables.rows[at + 1 + i];
				if (t <= right.w) {
					const left = b.tables.rows[at + i];
					const span = right.w - left.w;
					const u: float32 = span > 0.0 ? (t - left.w) / span : 1.0;
					if (head.z == GRADIENT_FIXED) { rgb = right.xyz; } else { rgb = keyColorMix(left.xyz, right.xyz, u, head.z, head.w); }
					break;
				}
			}
		}
	}
	const alphas = head.y as int32;
	const base = at + 1 + colors;
	let alpha: float32 = 1.0;
	if (alphas > 0) {
		const first = b.tables.rows[base];
		alpha = first.x;
		if (t > first.y) {
			alpha = b.tables.rows[base + alphas - 1].x;
			for (let i = 1; i < alphas; i++) {
				const right = b.tables.rows[base + i];
				if (t <= right.y) {
					const left = b.tables.rows[base + i - 1];
					const span = right.y - left.y;
					const u: float32 = span > 0.0 ? (t - left.y) / span : 1.0;
					alpha = head.z == GRADIENT_FIXED ? right.x : left.x + (right.x - left.x) * u;
					break;
				}
			}
		}
	}
	return vec4f(rgb.x, rgb.y, rgb.z, alpha);
}

function lerp4(a: Vec4f, c: Vec4f, u: float32): Vec4f {
	return vec4f(a.x + (c.x - a.x) * u, a.y + (c.y - a.y) * u, a.z + (c.z - a.z) * u, a.w + (c.w - a.w) * u);
}

// MinMaxGradient.Evaluate (curve.ms) over GradientKind's numbers.
export function tableMinMaxGradient(b: StepBindings, at: int32, t: float32, r: float32): Vec4f {
	const head = b.tables.rows[at];
	if (head.x == 0.0) { return b.tables.rows[at + 2]; }
	if (head.x == 2.0) { return lerp4(b.tables.rows[at + 1], b.tables.rows[at + 2], r); }
	let high = vec4f(0.0, 0.0, 0.0, 0.0);
	let low = vec4f(0.0, 0.0, 0.0, 0.0);
	const gradients: int32 = head.x == 3.0 ? 2 : 1;
	for (let i = 0; i < gradients; i++) {
		const c = tableGradient(b, (i == 0 ? head.y : head.z) as int32, head.x == 4.0 ? r : t);
		if (i == 0) { high = c; } else { low = c; }
	}
	return head.x == 3.0 ? lerp4(low, high, r) : high;
}

// The value of ask `q` (simTables.ms), read at the one of the loop's `times` it names; `fresh` seeds
// a draw made anew each step.
export function asked(b: StepBindings, q: Vec4f, seed: uint32, fresh: uint32, times: Vec3f): float32 {
	const t: float32 = q.z == 1.0 ? times.y : (q.z == 2.0 ? times.z : times.x);
	const salt = vec2u(vec2i(q.w as int32, 0)).x / 2;
	let r: float32 = 0.0;
	if (salt > 0) { r = unitDraw(q.z == EACH_STEP ? fresh : seed, salt); }
	return tableMinMaxCurve(b, q.x as int32, t, r);
}

function givesAll(q: Vec4f): boolean {
	return vec2u(vec2i(q.w as int32, 0)).x % 2 == 1;
}

// The values of a particle's modules at its age, a module that is off at what leaves the particle
// alone, and its noise. Named, because no shader language returns an array alike.
export struct ModuleValues {
	influence: float32;
	gravity: float32;
	inherit: float32;
	speedScale: float32;
	force: Vec3f;
	velocity: Vec3f;
	orbital: Vec3f;
	offset: Vec3f;
	radial: float32;
	limit: Vec3f;
	drag: float32;
	spin: Vec3f;
	size: Vec3f;
	frame: float32;
	startFrame: float32;
	external: float32;
	acceleration: Vec3f;
	// Collision's bounce, dampen and lifetimeLoss.
	collision: Vec3f;
	noise: NoisePush;
}

export function modulesOf(b: StepBindings, s: SimParams, seed: uint32, aged: SimParticle, tN: float32): ModuleValues {
	let v: float32[SIM_VALUES] = [0.0];
	for (let i = 0; i < SIM_VALUE_ROWS; i++) {
		const row = b.tables.rows[ASK_CONSTANTS + i];
		v[i * 4] = row.x;
		v[i * 4 + 1] = row.y;
		v[i * 4 + 2] = row.z;
		v[i * 4 + 3] = row.w;
	}
	const asks = b.tables.rows[ASK_HEADER];
	const fresh = mix(seed, vec2u(vec2i(s.origin.w as int32, 0)).x);
	let sheetT: float32 = 0.0;
	if (s.modules.w >= 0.0) { sheetT = sheetTime(tN, b.tables.rows[s.modules.w as int32].y); }
	for (let i = asks.x as int32; i < (asks.y as int32); i++) {
		const q = b.tables.rows[i];
		const to = q.y as int32;
		const value = asked(b, q, seed, fresh, vec3f(tN, sheetT, s.turbulence.w));
		v[to] = value;
		if (givesAll(q)) {
			v[to + 1] = value;
			v[to + 2] = value;
		}
	}
	let noise: NoisePush = { velocity: vec3f(0.0, 0.0, 0.0), spin: 0.0, size: 1.0 };
	if (s.modules.x >= 0.0) {
		const at = s.modules.x as int32;
		const settings = b.tables.rows[at + 1];
		const drift: NoiseDrift = { cell: s.noiseCell, fraction: s.noiseFraction };
		let field = noiseField(aged.position, b.tables.rows[at], settings.y, drift);
		if (settings.z == 1.0) {
			const times = vec3f((field.x + 1.0) * 0.5, (field.y + 1.0) * 0.5, (field.z + 1.0) * 0.5);
			for (let i = asks.y as int32; i < (asks.z as int32); i++) {
				const q = b.tables.rows[i];
				v[q.y as int32] = asked(b, q, seed, seed, times);
			}
			field = vec3f(v[V_REMAP], v[V_REMAP + 1], v[V_REMAP + 2]);
		}
		noise = noisePush(
			field, vec3f(v[V_NOISE_STRENGTH], v[V_NOISE_STRENGTH + 1], v[V_NOISE_STRENGTH + 2]),
			v[V_NOISE_POSITION] * settings.x, v[V_NOISE_SPIN], v[V_NOISE_SIZE],
		);
	}
	return {
		influence: s.motion.x >= 0.0 ? v[V_INFLUENCE] : s.turbulence.z,
		gravity: v[V_GRAVITY],
		inherit: v[V_INHERIT],
		speedScale: v[V_SPEED_SCALE],
		force: vec3f(v[V_FORCE], v[V_FORCE + 1], v[V_FORCE + 2]),
		velocity: vec3f(v[V_VELOCITY], v[V_VELOCITY + 1], v[V_VELOCITY + 2]),
		orbital: vec3f(v[V_ORBITAL], v[V_ORBITAL + 1], v[V_ORBITAL + 2]),
		offset: vec3f(v[V_OFFSET], v[V_OFFSET + 1], v[V_OFFSET + 2]),
		radial: v[V_RADIAL],
		limit: vec3f(v[V_LIMIT], v[V_LIMIT + 1], v[V_LIMIT + 2]),
		drag: v[V_DRAG],
		spin: vec3f(v[V_SPIN], v[V_SPIN + 1], v[V_SPIN + 2]),
		size: vec3f(v[V_SIZE], v[V_SIZE + 1], v[V_SIZE + 2]),
		frame: v[V_FRAME],
		startFrame: v[V_START_FRAME],
		external: v[V_EXTERNAL],
		acceleration: vec3f(v[V_ACCELERATION], v[V_ACCELERATION + 1], v[V_ACCELERATION + 2]),
		collision: vec3f(v[V_BOUNCE], v[V_DAMPEN], v[V_LOSS]),
		noise,
	};
}

export function movesOf(
	b: StepBindings, s: SimParams, slot: uint32, aged: SimParticle, values: ModuleValues, dt: float32,
): MoveValues {
	const stride = simStride(s);
	let m: MoveValues = {
		gravity: values.gravity,
		influence: saturate(values.influence),
		force: vec3f(0.0, 0.0, 0.0), animated: values.noise.velocity + s.emitter.xyz * values.inherit,
		speedScale: values.speedScale,
		drag: 0.0, dragBySpeed: 0.0, cap: vec4f(0.0, 0.0, 0.0, -1.0), dampen: 0.0,
	};
	if (s.motion.y >= 0.0) { m.force = intoSimulation(s, values.force, b.tables.rows[s.motion.y as int32].x); }
	if (s.motion.z >= 0.0) {
		const from = aged.position - (s.origin.xyz + values.offset);
		const linear = intoSimulation(s, values.velocity, b.tables.rows[s.motion.z as int32].x);
		m.animated = linear + orbitVelocity(from, values.orbital, values.radial, dt) + m.animated;
	}
	if (s.motion.w >= 0.0) {
		const limit = b.tables.rows[s.motion.w as int32];
		m.drag = values.drag;
		if (limit.z == 1.0) { m.drag = dragBySize(values.drag, b.columns[cell(SIZE_X, stride, slot)].v); }
		m.dragBySpeed = limit.y;
		m.cap = vec4f(values.limit.x, values.limit.y, values.limit.z, limit.x);
		m.dampen = limit.w;
	}
	return m;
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
	const asks = b.tables.rows[ASK_HEADER];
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
	let bySpeed = vec3f(0.0, 0.0, 0.0);
	if (s.modules.z >= 0.0) {
		const range = b.tables.rows[s.modules.z as int32];
		bySpeed.x = within(range.x, range.y, speed);
	}
	if (s.speedLooks.x >= 0.0) {
		const range = b.tables.rows[s.speedLooks.x as int32];
		bySpeed.y = within(range.x, range.y, speed);
	}
	// V_SPEED_SPIN's three values and V_SPEED_SIZE's.
	let fast: float32[8] = [0.0];
	for (let i = 0; i < 2; i++) {
		const row = b.tables.rows[ASK_CONSTANTS + SPEED_VALUE_ROW + i];
		fast[i * 4] = row.x;
		fast[i * 4 + 1] = row.y;
		fast[i * 4 + 2] = row.z;
		fast[i * 4 + 3] = row.w;
	}
	for (let i = asks.z as int32; i < (asks.w as int32); i++) {
		const q = b.tables.rows[i];
		const to = q.y as int32;
		const value = asked(b, q, seed, seed, bySpeed);
		fast[to - V_SPEED_SPIN] = value;
		if (givesAll(q)) {
			fast[to - V_SPEED_SPIN + 1] = value;
			fast[to - V_SPEED_SPIN + 2] = value;
		}
	}
	if (s.modules.x >= 0.0 || s.modules.y >= 0.0 || s.modules.z >= 0.0) {
		const from = vec3f(b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v, b.columns[cell(ROT_Z, stride, slot)].v);
		const spin = vec3f(
			values.spin.x + fast[0], values.spin.y + fast[1],
			noise.spin + values.spin.z + fast[2],
		);
		const angles = turned(from, spin, rotationSign(seed, s.speedLooks.w), dt);
		b.columns[cell(ROT_X, stride, slot)].v = angles.x;
		b.columns[cell(ROT_Y, stride, slot)].v = angles.y;
		b.columns[cell(ROT_Z, stride, slot)].v = angles.z;
	}
	if (s.modules.w >= 0.0) {
		const at = s.modules.w as int32;
		const sheet: SheetRows = { mode: b.tables.rows[at], tiles: b.tables.rows[at + 1], speeds: b.tables.rows[at + 2] };
		b.columns[cell(FRAME, stride, slot)].v = sheetFrame(sheet, seed, values.frame, values.startFrame, p.age, speed);
	}
	if (s.looks.x >= 0.0 || s.speedLooks.x >= 0.0 || s.modules.x >= 0.0) {
		b.columns[cell(SIZE_X, stride, slot)].v =
			b.columns[cell(START_SIZE_X, stride, slot)].v * values.size.x * fast[3] * noise.size;
		b.columns[cell(SIZE_Y, stride, slot)].v =
			b.columns[cell(START_SIZE_Y, stride, slot)].v * values.size.y * fast[4] * noise.size;
		b.columns[cell(SIZE_Z, stride, slot)].v =
			b.columns[cell(START_SIZE_Z, stride, slot)].v * values.size.z * fast[5] * noise.size;
	}
	if (s.looks.w >= 0.0 || s.speedLooks.y >= 0.0) {
		let c = vec4f(1.0, 1.0, 1.0, 1.0);
		for (let i = 0; i < 2; i++) {
			let gradient: float32 = s.looks.w;
			let t: float32 = tN;
			let salt: uint32 = DRAW_COLOR_LIFE;
			if (i == 1) {
				gradient = -1.0;
				salt = DRAW_COLOR_SPEED;
				if (s.speedLooks.y >= 0.0) {
					const at = b.tables.rows[s.speedLooks.y as int32];
					gradient = at.x;
					t = within(at.y, at.z, speed);
				}
			}
			if (gradient >= 0.0) { c = c * tableMinMaxGradient(b, gradient as int32, t, unitDraw(seed, salt)); }
		}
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
	const p = moveParticle(aged, s, movesOf(b, s, slot, aged, values, dt));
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
