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
	Column, DRAW_COLOR, DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, DRAW_FORCE, DRAW_LIFETIME, DRAW_LIMIT, DRAW_SIZE,
	DRAW_SIZE_LIFE, DRAW_SIZE_SPEED, DRAW_SIZE_Y, DRAW_SIZE_Z, DRAW_SPEED, DRAW_TURBULENCE, DRAW_VELOCITY, MoveValues, SimParams, SimParticle, SimStep, StartValues, Word, ageParticle,
	dragBySize, initParticle, intoSimulation, isDead, moveParticle, orbitVelocity, particleStep, simParams, simReadSlot,
	simSpawnCount, simStride, simWriteSlot, spawnSeed, within,
} from "./simBlocks";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, PARTICLE_COLUMNS, PENDING, POS_X, POS_Y, POS_Z, SIZE_X, SIZE_Y,
	SIZE_Z, START_A, START_B, START_G, START_R, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z,
	columnStride,
} from "./columns";
import { GRADIENT_FIXED, keyColorMix, segmentValue } from "./curveRows";
import { unitDraw } from "./curve";
import { SimCurves, SimTables } from "./simTables";
import { ShapeRows } from "./shapeBlock";
import { AxisRows, EmitterRows, SPAWN_TABLE_RUNS, SpawnRun, SpawnTable, runInstant, spawnTable } from "./spawnRun";
import { shaderCompute } from "../shader/program";
import {
	AtomicU32, Vec3f, Vec3u, Vec4f, access, atomicAdd, atomicLoad, atomicStore, atomicSub, binding, builtin, max, min,
	saturate, sqrt, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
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

// What init and update bind; a program declares only what its kernel reads.
export struct StepBindings {
	@binding(0) params: SimParams;
	// Init's runs, and the step's curves: the start tables for init, the lifetime tables for update.
	@binding(1) table: SpawnTable;
	@binding(2) tables: SimTables;
	@binding(0) @access(read_write) columns: Column[];
	@binding(1) @access(read_write) seeds: Word[];
	@binding(2) @access(read_write) dead: Word[];
	@binding(3) @access(read_write) counters: Counter[];
	@binding(4) @access(read_write) readList: Word[];
	@binding(5) @access(read_write) writeList: Word[];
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

function cell(column: int32, stride: uint32, slot: uint32): uint32 {
	return vec2u(vec2i(column, 0)).x * stride + slot;
}

export function simInitCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, startSize: b.params.startSize, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, origin: b.params.origin,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
	};
	const k = input.id.x;
	const place = k as float32;
	const free = atomicLoad(b.counters[COUNT_DEAD_SNAPSHOT].v);
	if (k >= simSpawnCount(s) || place + b.table.batch.z >= (free as float32)) { return; }
	let at: int32 = 0;
	for (let i = 1; i < SPAWN_TABLE_RUNS; i++) {
		if ((i as float32) < b.table.batch.x && place >= b.table.runs[i * 3 + 2].z) { at = i; }
	}
	const run: SpawnRun = {
		due: b.table.runs[at * 3], cycle: b.table.runs[at * 3 + 1], place: b.table.runs[at * 3 + 2],
	};
	const shape: ShapeRows = {
		kind: b.table.kind, cone: b.table.cone, modes: b.table.modes, blend: b.table.blend,
		toX: b.table.shapeX, toY: b.table.shapeY, toZ: b.table.shapeZ,
	};
	const emitter: EmitterRows = {
		toX: b.table.toX, toY: b.table.toY, toZ: b.table.toZ, velocity: b.table.velocity, timers: b.table.timers,
	};
	const top = atomicSub(b.counters[COUNT_DEAD].v, 1);
	const slot = b.dead[top - 1].v;
	const seed = spawnSeed(s, k);
	const born = runInstant(run, place - run.place.z);
	const start = startValues(b, s, seed, born.cycleN);
	const p = initParticle(emitter, shape, run, born, start, seed, place - run.place.z);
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
	const listed = atomicAdd(b.counters[simReadSlot(s)].v, 1);
	b.readList[listed].v = slot;
}

export function simArgsCs(input: SimInput, b: ArgsBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, startSize: b.params.startSize, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, origin: b.params.origin,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
	};
	if (input.id.x != 0) { return; }
	const n = atomicLoad(b.counters[simReadSlot(s)].v);
	b.args[0].v = (n + 63) / 64;
	b.args[1].v = 1;
	b.args[2].v = 1;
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
	const high = tableCurve(b, at + 1, t);
	if (head.x == 1.0) { return high * head.y; }
	const low = tableCurve(b, head.w as int32, t);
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
	if (head.x == 1.0) { return tableGradient(b, head.y as int32, t); }
	if (head.x == 2.0) { return lerp4(b.tables.rows[at + 1], b.tables.rows[at + 2], r); }
	if (head.x == 3.0) { return lerp4(tableGradient(b, head.z as int32, t), tableGradient(b, head.y as int32, t), r); }
	return tableGradient(b, head.y as int32, r);
}

// T0's spawnAt draws of the start values, a size floored at 0 as Unity floors it.
function startValues(b: StepBindings, s: SimParams, seed: uint32, cycleN: float32): StartValues {
	const at = s.startSize;
	const x = max(0.0, tableMinMaxCurve(b, at.x as int32, cycleN, unitDraw(seed, DRAW_SIZE)));
	let size = vec3f(x, x, x);
	if (at.y >= 0.0) {
		size = vec3f(
			x, max(0.0, tableMinMaxCurve(b, at.y as int32, cycleN, unitDraw(seed, DRAW_SIZE_Y))),
			max(0.0, tableMinMaxCurve(b, at.z as int32, cycleN, unitDraw(seed, DRAW_SIZE_Z))),
		);
	}
	return {
		lifetime: tableMinMaxCurve(b, s.start.x as int32, cycleN, unitDraw(seed, DRAW_LIFETIME)),
		speed: tableMinMaxCurve(b, s.start.y as int32, cycleN, unitDraw(seed, DRAW_SPEED)),
		size,
		color: tableMinMaxGradient(b, s.start.z as int32, cycleN, unitDraw(seed, DRAW_COLOR)),
	};
}

// The three curves whose rows `at` names; x's value for all three when y is -1.
function tableAxes(b: StepBindings, at: Vec4f, t: float32, r: float32): Vec3f {
	const x = tableMinMaxCurve(b, at.x as int32, t, r);
	if (at.y < 0.0) { return vec3f(x, x, x); }
	return vec3f(x, tableMinMaxCurve(b, at.y as int32, t, r), tableMinMaxCurve(b, at.z as int32, t, r));
}

// The modules of `s.motion` at the particle's age, `width` wide.
function moveValues(b: StepBindings, s: SimParams, p: SimParticle, seed: uint32, tN: float32, width: float32): MoveValues {
	let influence = saturate(s.turbulence.z);
	if (s.motion.x >= 0.0) {
		influence = saturate(tableMinMaxCurve(b, s.motion.x as int32, tN, unitDraw(seed, DRAW_TURBULENCE)));
	}
	let force = vec3f(0.0, 0.0, 0.0);
	if (s.motion.y >= 0.0) {
		const axes = b.tables.rows[s.motion.y as int32];
		force = intoSimulation(s, tableAxes(b, axes, tN, unitDraw(seed, DRAW_FORCE)), axes.w);
	}
	let animated = vec3f(0.0, 0.0, 0.0);
	let speedScale: float32 = 1.0;
	if (s.motion.z >= 0.0) {
		const at = s.motion.z as int32;
		const r = unitDraw(seed, DRAW_VELOCITY);
		const linear = b.tables.rows[at];
		const orbital = b.tables.rows[at + 1];
		const offset = b.tables.rows[at + 2];
		const from = p.position - (s.origin.xyz + tableAxes(b, offset, tN, r));
		animated = intoSimulation(s, tableAxes(b, linear, tN, r), linear.w) + orbitVelocity(
			from, tableAxes(b, orbital, tN, r), tableMinMaxCurve(b, orbital.w as int32, tN, r), particleStep(p, s),
		);
		speedScale = tableMinMaxCurve(b, offset.w as int32, tN, r);
	}
	let drag: float32 = 0.0;
	let dragBySpeed: float32 = 0.0;
	let cap = vec4f(0.0, 0.0, 0.0, -1.0);
	let dampen: float32 = 0.0;
	if (s.motion.w >= 0.0) {
		const at = s.motion.w as int32;
		const r = unitDraw(seed, DRAW_LIMIT);
		const axes = b.tables.rows[at];
		const resist = b.tables.rows[at + 1];
		drag = tableMinMaxCurve(b, resist.x as int32, tN, r);
		dragBySpeed = resist.y;
		if (resist.z == 1.0) { drag = dragBySize(drag, width); }
		cap = vec4f(tableAxes(b, axes, tN, r), axes.w);
		dampen = resist.w;
	}
	return { influence, force, animated, speedScale, drag, dragBySpeed, cap, dampen };
}

// sizeOverLifetime's and sizeBySpeed's scale of each axis.
function sizeScale(b: StepBindings, s: SimParams, seed: uint32, tN: float32, speed: float32): Vec3f {
	let k = vec3f(1.0, 1.0, 1.0);
	if (s.looks.x >= 0.0) { k = tableAxes(b, s.looks, tN, unitDraw(seed, DRAW_SIZE_LIFE)); }
	if (s.speedLooks.x >= 0.0) {
		const at = s.speedLooks.x as int32;
		const range = b.tables.rows[at + 1];
		k = k * tableAxes(b, b.tables.rows[at], within(range.x, range.y, speed), unitDraw(seed, DRAW_SIZE_SPEED));
	}
	return k;
}

// colorOverLifetime's colour times colorBySpeed's.
function colorScale(b: StepBindings, s: SimParams, seed: uint32, tN: float32, speed: float32): Vec4f {
	let c = vec4f(1.0, 1.0, 1.0, 1.0);
	if (s.looks.w >= 0.0) { c = tableMinMaxGradient(b, s.looks.w as int32, tN, unitDraw(seed, DRAW_COLOR_LIFE)); }
	if (s.speedLooks.y >= 0.0) {
		const at = b.tables.rows[s.speedLooks.y as int32];
		c = c * tableMinMaxGradient(b, at.x as int32, within(at.y, at.z, speed), unitDraw(seed, DRAW_COLOR_SPEED));
	}
	return c;
}

export function simUpdateCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, startSize: b.params.startSize, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, origin: b.params.origin,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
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
	if (isDead(aged)) {
		b.columns[cell(AGE, stride, slot)].v = aged.age;
		const top = atomicAdd(b.counters[COUNT_DEAD].v, 1);
		b.dead[top].v = slot;
		return;
	}
	const seed = b.seeds[slot].v;
	const tN = saturate(aged.age / aged.lifetime);
	const p = moveParticle(aged, s, moveValues(b, s, aged, seed, tN, b.columns[cell(SIZE_X, stride, slot)].v));
	b.columns[cell(POS_X, stride, slot)].v = p.position.x;
	b.columns[cell(POS_Y, stride, slot)].v = p.position.y;
	b.columns[cell(POS_Z, stride, slot)].v = p.position.z;
	b.columns[cell(VEL_X, stride, slot)].v = p.velocity.x;
	b.columns[cell(VEL_Y, stride, slot)].v = p.velocity.y;
	b.columns[cell(VEL_Z, stride, slot)].v = p.velocity.z;
	b.columns[cell(AGE, stride, slot)].v = p.age;
	b.columns[cell(PENDING, stride, slot)].v = p.pending;
	const speed = sqrt(p.move.x * p.move.x + p.move.y * p.move.y + p.move.z * p.move.z);
	if (s.looks.x >= 0.0 || s.speedLooks.x >= 0.0) {
		const k = sizeScale(b, s, seed, tN, speed);
		b.columns[cell(SIZE_X, stride, slot)].v = b.columns[cell(START_SIZE_X, stride, slot)].v * k.x;
		b.columns[cell(SIZE_Y, stride, slot)].v = b.columns[cell(START_SIZE_Y, stride, slot)].v * k.y;
		b.columns[cell(SIZE_Z, stride, slot)].v = b.columns[cell(START_SIZE_Z, stride, slot)].v * k.z;
	}
	if (s.looks.w >= 0.0 || s.speedLooks.y >= 0.0) {
		const c = colorScale(b, s, seed, tN, speed);
		b.columns[cell(COLOR_R, stride, slot)].v = b.columns[cell(START_R, stride, slot)].v * c.x;
		b.columns[cell(COLOR_G, stride, slot)].v = b.columns[cell(START_G, stride, slot)].v * c.y;
		b.columns[cell(COLOR_B, stride, slot)].v = b.columns[cell(START_B, stride, slot)].v * c.z;
		b.columns[cell(COLOR_A, stride, slot)].v = b.columns[cell(START_A, stride, slot)].v * c.w;
	}
	const listed = atomicAdd(b.counters[simWriteSlot(s)].v, 1);
	b.writeList[listed].v = slot;
}

export function simFinishCs(input: SimInput, b: FinishBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, startSize: b.params.startSize, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, origin: b.params.origin,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
	};
	if (input.id.x != 0) { return; }
	const dead = atomicLoad(b.counters[COUNT_DEAD].v);
	atomicStore(b.counters[COUNT_DEAD_SNAPSHOT].v, dead);
	atomicStore(b.counters[simReadSlot(s)].v, 0);
	const written = atomicLoad(b.counters[simWriteSlot(s)].v);
	b.args[DRAW_INSTANCES_WORD].v = written;
}

// One Program.Particle instance per slot (position, width, rgba; particleWriter.ms
// writeParticlePoints reads SIZE_X and the colour columns the same way), a dead or never-born slot
// a quad of width 0, as Godot's copy writes an inactive particle's transform as zero
// (particles_copy.glsl @e7cfa29).
export struct PointParams {
	// x the columns' stride, y the capacity.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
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
	const width = b.columns[cell(SIZE_X, stride, slot)].v;
	const p = vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	);
	const toX = b.params.toX;
	const toY = b.params.toY;
	const toZ = b.params.toZ;
	b.instances[slot * 2].v = vec4f(
		p.x * toX.x + p.y * toX.y + p.z * toX.z + toX.w,
		p.x * toY.x + p.y * toY.y + p.z * toY.z + toY.w,
		p.x * toZ.x + p.y * toZ.y + p.z * toZ.z + toZ.w,
		live ? width : 0.0,
	);
	b.instances[slot * 2 + 1].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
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

// One step of `step`'s spawns and every live particle, recorded into the frame's encoder; init
// reads the curves of `step.start` and `step.startSize` from `curves.startTables`, the update those
// of `step.looks` and `step.motion` from `curves.tables`.
export function stepGpu(ref sim: GpuSimState, step: SimStep, curves: SimCurves): void {
	const readA = sim.parity == 0;
	const list: uint32 = (readA ? COUNT_LIST_A : COUNT_LIST_B) as uint32;
	const s: SimParams = simParams(step, sim.stride as uint32, sim.capacity as uint32, sim.spawned, 0, list);
	let resources = sim.buffers;
	resources[SLOT_READ] = readA ? sim.listA : sim.listB;
	resources[SLOT_WRITE] = readA ? sim.listB : sim.listA;
	beginComputePass();
	let before: uint32 = 0;
	for (let first = 0; first < (step.spawns.runs.length as int32); first += SPAWN_TABLE_RUNS) {
		const table: SpawnTable = spawnTable(step.spawns, first, before as float32);
		const count: uint32 = table.batch.y as uint32;
		run(simInitProgram, simParams(
			step, sim.stride as uint32, sim.capacity as uint32, sim.spawned + before, count, list,
		), resources[0..SLOTS]);
		applyComputeUniformsOf(1, [table][0..1]);
		applyComputeUniformsOf(2, [curves.startTables][0..1]);
		computeDispatch(((count as int32) + SIM_WORKGROUP - 1) / SIM_WORKGROUP, 1, 1);
		before = before + count;
	}
	run(simArgsProgram, s, resources[0..SLOTS]);
	computeDispatch(1, 1, 1);
	run(simUpdateProgram, s, resources[0..SLOTS]);
	applyComputeUniformsOf(2, [curves.tables][0..1]);
	computeDispatchIndirect(sim.buffers[SLOT_ARGS], 0);
	run(simFinishProgram, s, resources[0..SLOTS]);
	computeDispatch(1, 1, 1);
	endComputePass();
	sim.spawned = sim.spawned + before;
	sim.parity = readA ? 1 : 0;
}

// Writes every slot as a Program.Particle instance into `instances` (2 * capacity vec4), in its
// own compute pass after the step.
export function writePointsGpu(sim: GpuSimState, instances: uint32, toWorld: AxisRows): void {
	const params: PointParams = {
		shape: vec4f(sim.stride as float32, sim.capacity as float32, 0.0, 0.0),
		toX: toWorld.x, toY: toWorld.y, toZ: toWorld.z,
	};
	beginComputePass();
	applyComputePipeline(computePipelineFor(simPointsProgram) as uint32);
	applyComputeResources([sim.buffers[SLOT_COLUMNS], instances][0..2], [], [], []);
	applyComputeUniformsOf(0, [params][0..1]);
	computeDispatch((sim.capacity + SIM_WORKGROUP - 1) / SIM_WORKGROUP, 1, 1);
	endComputePass();
}
