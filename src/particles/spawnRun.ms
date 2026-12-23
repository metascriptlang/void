// The spawns one step of an emitter makes, as runs: a rate's, a burst's or a distance's, each one
// row set that says when its k-th particle was born. T0 walks a run's particles; the GPU target
// uploads the runs, as Unity's spawner fills spawnBuffer and VFXInit.template:110-155 finds a
// thread's event (@09e812d).

import { Vec4f, min, vec4f } from "../shader/std";
import { Mat4, Vec3 } from "../math/math3d";
import { ShapeRows } from "./shapeBlock";

export struct SpawnRun {
	// Particle k of the run was due (x + count - 1 - k) / y seconds before the end of its span, or x
	// seconds when y is 0, never before the span began, z seconds; the span ended w seconds before
	// the step did.
	due: Vec4f;
	// x count, y the cycle time at the span's end, z the cycle's duration, w the normalized cycle
	// time every particle reads, or -1 when each reads its own.
	cycle: Vec4f;
	// x the first particle's place among y, the spawns BurstSpread divides; z the spawns of the
	// table's earlier runs, set when it is packed; w unused.
	place: Vec4f;
}

export struct AxisRows {
	x: Vec4f;
	y: Vec4f;
	z: Vec4f;
}

export function axisRows(m: Mat4): AxisRows {
	return {
		x: vec4f(m.m11, m.m21, m.m31, m.m41),
		y: vec4f(m.m12, m.m22, m.m32, m.m42),
		z: vec4f(m.m13, m.m23, m.m33, m.m43),
	};
}

// The emitter of a step: its matrix by output axis (xyz the row vector's factors, w the
// translation at the step's end), the velocity that moves a spawn back along its path (T0's
// emitterAt), and the shape's timers.
export struct EmitterRows {
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	velocity: Vec4f;
	// x the arc's phase and y its speed, z the radius's phase and w its speed.
	timers: Vec4f;
}

// What an emitter spawns in one step.
export struct StepSpawns {
	shape: ShapeRows;
	emitter: EmitterRows;
	runs: Vec<SpawnRun>;
}

export const SPAWN_TABLE_RUNS: int32 = 16;
export const SPAWN_TABLE_ROWS: int32 = 48;

// Up to SPAWN_TABLE_RUNS of a step's runs as the init kernel's uniform block: ShapeRows'
// and EmitterRows' fields, which a block holds flat, then each run's rows.
export struct SpawnTable {
	kind: Vec4f;
	cone: Vec4f;
	modes: Vec4f;
	blend: Vec4f;
	shapeX: Vec4f;
	shapeY: Vec4f;
	shapeZ: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	velocity: Vec4f;
	timers: Vec4f;
	// x the table's runs, y their spawns, z the step's spawns before them, w unused.
	batch: Vec4f;
	runs: Vec4f[SPAWN_TABLE_ROWS];
}

// A particle's seconds from its birth to the end of the step, and its normalized cycle time.
export struct SpawnInstant {
	age: float32;
	cycleN: float32;
}

export function runInstant(r: SpawnRun, k: float32): SpawnInstant {
	const due: float32 = r.due.y > 0.0 ? (r.due.x + (r.cycle.x - 1.0 - k)) / r.due.y : r.due.x;
	const back: float32 = min(due, r.due.z);
	const age: float32 = back + r.due.w;
	if (r.cycle.w >= 0.0) { return { age, cycleN: r.cycle.w }; }
	let at: float32 = r.cycle.y - back;
	if (at >= r.cycle.z) { at = at - r.cycle.z; }
	const n: float32 = at / r.cycle.z;
	return { age, cycleN: n < 0.0 ? 0.0 : n > 1.0 ? 1.0 : n };
}

export function emitterRows(world: Mat4, velocity: Vec3, timers: Vec4f): EmitterRows {
	const to: AxisRows = axisRows(world);
	return {
		toX: to.x, toY: to.y, toZ: to.z,
		velocity: vec4f(velocity.x, velocity.y, velocity.z, 0.0),
		timers,
	};
}

// The table of the step's runs from run `first` on, after `before` spawns of its earlier tables.
export function spawnTable(
	s: Borrow<StepSpawns>, first: int32, before: float32,
): SpawnTable {
	let table: SpawnTable = {
		kind: s.shape.kind, cone: s.shape.cone, modes: s.shape.modes, blend: s.shape.blend,
		shapeX: s.shape.toX, shapeY: s.shape.toY, shapeZ: s.shape.toZ,
		toX: s.emitter.toX, toY: s.emitter.toY, toZ: s.emitter.toZ,
		velocity: s.emitter.velocity, timers: s.emitter.timers,
		batch: vec4f(0.0, 0.0, before, 0.0),
		runs: [],
	};
	let count: int32 = 0;
	let spawns: float32 = 0.0;
	while (count < SPAWN_TABLE_RUNS && first + count < (s.runs.length as int32)) {
		const run: SpawnRun = s.runs[first + count];
		table.runs[count * 3] = run.due;
		table.runs[count * 3 + 1] = run.cycle;
		table.runs[count * 3 + 2] = vec4f(run.place.x, run.place.y, spawns, 0.0);
		spawns = spawns + run.cycle.x;
		count = count + 1;
	}
	table.batch = vec4f(count as float32, spawns, before, 0.0);
	return table;
}
