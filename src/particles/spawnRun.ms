// The spawns one step of an emitter makes, as runs: a rate's, a burst's or a distance's, each one
// row set that says when its k-th particle was born. T0 walks a run's particles; the GPU target
// uploads the runs, as Unity's spawner fills spawnBuffer and VFXInit.template:110-155 finds a
// thread's event (@09e812d).

import { Vec4f, min } from "../shader/std";

export struct SpawnRun {
	// Particle k of the run was due (x + count - 1 - k) / y seconds before the end of its span, or x
	// seconds when y is 0, never before the span began, z seconds; the span ended w seconds before
	// the step did.
	due: Vec4f;
	// x count, y the cycle time at the span's end, z the cycle's duration, w the normalized cycle
	// time every particle reads, or -1 when each reads its own.
	cycle: Vec4f;
	// x the first particle's place among y, the spawns BurstSpread divides; z and w unused.
	place: Vec4f;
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
