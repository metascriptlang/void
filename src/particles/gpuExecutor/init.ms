import { StepBindings } from "../stepBindings";
import { startOf } from "../moduleValues";
import {
	SimParams, SimParticle, StartValues, emitted, inheriting, initParticle, simSpawnCount,
	simStride, spawnBase, spawnPlace, spawnSeed,
} from "../simBlocks";
import {
	AGE, BIRTH_CARRY, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, PENDING, POS_X, POS_Y, POS_Z,
	RIBBON, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y, SIZE_Z, START_A, START_B, START_G, START_R,
	START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z,
} from "../columns";
import { SHAPE_FIELD, SHAPE_MESH, ShapeRows, ShapeSpot, shapeSpot } from "../shapeBlock";
import { EmitterRows, SPAWN_TABLE_RUNS, SpawnInstant, SpawnRun, runInstant } from "../spawnRun";
import { atomicAdd, atomicLoad, atomicSub, vec2i, vec2u, vec3f, vec4f } from "../../shader/std";
import { INSIDE, SimInput, cell } from "./cells";
import { COUNT_BIRTHS, COUNT_BORN, COUNT_DEAD, COUNT_DEAD_SNAPSHOT } from "./counters";

// Fills `slot` with a newborn, the system's `number`-th from 1; answers the slot.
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
	return slot;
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
// app placed, moved by the emitter unless that lies in the simulation's space. Answers its slot.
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
	const _slot = bear(b, s, k, shapeAsked(b), nowhere);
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
	const _slot = storeBorn(b, s, slot, seed, before + 1, inheriting(
		initParticle(emitter, shape, run, born, start, seed, rotation.w), velocity.xyz, start.inherit,
	), start);
}
