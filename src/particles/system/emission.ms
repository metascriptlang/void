import { Vec3 } from "../../math/math3d";
import { Burst, SimTarget } from "../asset";
import { DRAW_BURST_COUNT } from "../simBlocks";
import { mix, unitDraw } from "../curve";
import { ShapeRows } from "../shapeBlock";
import { SpawnRun, runInstant } from "../spawnRun";
import { vec4f } from "../../shader/std";
import { ParticleSystem } from "./state";
import { DRAW_RATE, DRAW_BURST, DRAW_PHASE } from "./draws";
import { saturate } from "./values";
import { normalizedTime } from "./clock";
import { spawnParticle, shapeOf } from "./spawn";

// The runs the step's emitter hands to the GPU target; T0 births them as they come.
export let stepRuns: Vec<SpawnRun> = [];

// The emitter's clock for one step, the same on both targets: its timers, then the spawns due.
export function advanceEmitter(ref sys: ParticleSystem, h64: float64): void {
	stepRuns.length = 0;
	sys.stepIndex = sys.stepIndex + 1;
	sys.arcPhase = sys.arcPhase
		+ (sys.curves.arcSpeed.evaluate(normalizedTime(sys), 0.0) as float64) * h64;
	sys.radiusPhase = sys.radiusPhase
		+ (sys.curves.radiusSpeed.evaluate(normalizedTime(sys), 0.0) as float64) * h64;
	if (sys.asset.noise.enabled) {
		sys.noiseScroll = sys.noiseScroll
			+ (sys.curves.noiseScroll.evaluate(normalizedTime(sys), 0.0) as float64) * h64;
	}
	if (sys.playing) { advanceTime(sys, h64); }
}

// Start delay, then the cycle clock, kept in float32 as Unity's is: `sys.time` holds a float32
// value, each step adds the step as float32, and a step that reaches the end of a looping cycle
// wraps by subtracting the duration (tests/unity/goldens/tie_*).
function advanceTime(ref sys: ParticleSystem, h: float64): void {
	let dt: float64 = h;
	if (sys.delayLeft > 0.0) {
		sys.delayLeft = sys.delayLeft - dt;
		if (sys.delayLeft > 0.0) { return; }
		dt = -sys.delayLeft;
		sys.delayLeft = 0.0;
	}
	if (!sys.emitting) { return; }
	const duration: float32 = sys.asset.main.duration;
	const t0: float32 = sys.time as float32;
	const t1: float32 = t0 + (dt as float32);
	const wraps: boolean = !(t1 < duration);
	emitStep(sys, t0, t1, h);
	if (!wraps) {
		sys.time = t1 as float64;
		return;
	}
	if (!sys.asset.main.loop) {
		sys.time = duration as float64;
		sys.emitting = false;
		return;
	}
	sys.cycle = sys.cycle + 1;
	let rest: float32 = t1 - duration;
	while (rest >= duration) {
		rest = rest - duration;
		sys.cycle = sys.cycle + 1;
	}
	emitBursts(sys, 0.0, rest, 0.0, h as float32);
	sys.time = rest as float64;
}

// Births a run's particles, oldest first, or hands the run to the GPU target.
function emitRun(ref sys: ParticleSystem, run: SpawnRun): void {
	if (sys.simTarget == SimTarget.Gpu) {
		stepRuns.push(run);
		return;
	}
	const count: int32 = run.cycle.x as int32;
	if (count < 1) { return; }
	const shape: ShapeRows = shapeOf(sys);
	for (let k = 0; k < count; k++) {
		const born = runInstant(run, k as float32);
		spawnParticle(sys, shape, born.age, born.cycleN, {
			index: (run.place.x as int32) + k, count: run.place.y as int32, arcTimer: 0.0,
			radiusTimer: 0.0,
		});
	}
}

// The part of a step that emits: `span` seconds up to cycle time `t1`. `after` is what the step has
// past the end of the cycle, `lastAfter` the same when no cycle follows, else 0.
struct EmitSpan {
	t1: float32;
	duration: float32;
	span: float32;
	after: float32;
	lastAfter: float32;
}

// Emission over one step from cycle time `t0` to `t1`, which may pass the end of the cycle; every
// spawn is placed at its own instant.
function emitStep(ref sys: ParticleSystem, t0: float32, t1: float32, h: float64): void {
	if (!sys.asset.emission.enabled) { return; }
	const duration: float32 = sys.asset.main.duration;
	const wraps: boolean = !(t1 < duration);
	const last: boolean = wraps && !sys.asset.main.loop;
	const end: float32 = wraps ? duration : t1;
	const after: float32 = wraps ? t1 - duration : 0.0;
	const s: EmitSpan = {
		t1, duration, span: last ? duration - t0 : t1 - t0, after,
		lastAfter: last ? after : 0.0,
	};
	const cycleN: float32 = saturate(t0 / duration);
	const rateDraw: float32 = unitDraw(mix(sys.systemSeed, sys.stepIndex), DRAW_RATE);
	const rate: float32 = sys.curves.rateOverTime.evaluate(cycleN, rateDraw);
	const jitter: float32 = sys.asset.emission.phaseRandomness;
	if (rate > 0.0 && s.span > 0.0) {
		if (jitter == 0.0) {
			emitByTime(sys, s, rate);
		} else {
			emitJittered(sys, s, rate, jitter);
		}
	}
	const distanceRate: float32 = sys.curves.rateOverDistance.evaluate(cycleN, rateDraw);
	if (distanceRate > 0.0 && end > t0) {
		emitByDistance(sys, s, distanceRate, end - t0, cycleN, h);
	}
	emitBursts(sys, t0, end, after, h as float32);
}

// Rate spawns carry the fractional count in float32 over the step's own length, so a spawn that
// falls exactly on a step end lands in the next step, as Unity's does
// (tests/unity/goldens/tie_emission_*).
function emitByTime(ref sys: ParticleSystem, s: EmitSpan, rate: float32): void {
	sys.emitCarry = sys.emitCarry + rate * s.span;
	const n: int32 = Math.floor(sys.emitCarry as float64) as int32;
	sys.emitCarry = sys.emitCarry - (n as float32);
	emitRun(sys, {
		due: vec4f(sys.emitCarry, rate, s.span, s.lastAfter),
		cycle: vec4f(n as float32, s.t1 - s.lastAfter, s.duration, -1.0),
		place: vec4f(0.0, n as float32, 0.0, 0.0),
	});
}

// Spawn j is due at count (j + 1) + jitter * u_j: later by up to `jitter` of the spacing, in order
// because jitter <= 1; the step counts its spawns first, for BurstSpread.
function emitJittered(ref sys: ParticleSystem, s: EmitSpan, rate: float32, jitter: float32): void {
	const carried: float32 = sys.emitCarry + rate * s.span;
	let n: int32 = 0;
	while (carried >= (n as float32) + jitteredDue(sys, jitter, n)) { n = n + 1; }
	for (let j = 0; j < n; j++) {
		const age: float32 = (carried - (j as float32) - jitteredDue(sys, jitter, j)) / rate;
		emitRun(sys, {
			due: vec4f(age, 0.0, s.span, s.lastAfter),
			cycle: vec4f(1.0, s.t1 - s.lastAfter, s.duration, -1.0),
			place: vec4f(j as float32, n as float32, 0.0, 0.0),
		});
	}
	sys.rateIndex = sys.rateIndex + (n as uint32);
	sys.emitCarry = carried - (n as float32);
}

// Where, in count units past the carry, the `ahead`-th next rate spawn falls under phase jitter.
function jitteredDue(sys: ParticleSystem, jitter: float32, ahead: int32): float32 {
	return 1.0
		+ jitter * unitDraw(mix(sys.systemSeed, sys.rateIndex + (ahead as uint32)), DRAW_PHASE);
}

// Spreads the spawns evenly over the `span` seconds that emit, each in the middle of its share.
function emitByDistance(
	ref sys: ParticleSystem, s: EmitSpan, rate: float32, span: float32, cycleN: float32, h: float64,
): void {
	const path: Vec3 = sys.stepTo - sys.stepFrom;
	const moved: float32 = path.length();
	const share: float64 = h > 0.0 ? (span as float64) / h : 1.0;
	sys.distanceCarry = sys.distanceCarry + ((rate * moved) as float64) * share;
	const n: int32 = Math.floor(sys.distanceCarry) as int32;
	sys.distanceCarry = sys.distanceCarry - (n as float64);
	if (n <= 0) { return; }
	emitRun(sys, {
		due: vec4f(0.5, (n as float32) / span, span, s.after),
		cycle: vec4f(n as float32, 0.0, s.duration, cycleN),
		place: vec4f(0.0, n as float32, 0.0, 0.0),
	});
}

function emitBursts(
	ref sys: ParticleSystem, a: float32, b: float32, after: float32, h: float32,
): void {
	if (!sys.asset.emission.enabled || !(b > a)) { return; }
	for (let i = 0; i < (sys.asset.emission.bursts.length as int32); i++) {
		emitBurst(sys, i, a, b, after, h);
	}
}

// The bursts due in the cycle span [a, b), which ends `after` seconds before the step does. The
// first occurrence of a burst is placed at its own time; a repeat, or any occurrence in a later
// cycle, is placed at the start of the step that holds it (tests/unity/goldens/tie_burst_*,
// burst_cycles, burst_loop_t0).
function emitBurst(
	ref sys: ParticleSystem, index: int32, a: float32, b: float32, after: float32, h: float32,
): void {
	const burst: Borrow<Burst> = sys.asset.emission.bursts[index];
	const time: float32 = burst.time;
	const cycles: int32 = burst.cycleCount;
	const interval: float32 = burst.repeatInterval;
	let j: int32 = 0;
	if (cycles != 1 && a > time) {
		j = Math.ceil(((a - time) / interval) as float64) as int32;
	}
	while (cycles == 0 || j < cycles) {
		const at: float32 = time + (cycles == 1 ? 0.0 : (j as float32) * interval);
		if (!(at < b)) { return; }
		if (at >= a) {
			const first: boolean = sys.cycle == 0 && j == 0;
			emitOccurrence(sys, index, j, at, first ? (b - at) + after : h);
		}
		if (cycles == 1) { return; }
		j = j + 1;
	}
}

// The `j`-th occurrence of a burst in this cycle, at cycle time `at`, when its probability draws
// it.
function emitOccurrence(
	ref sys: ParticleSystem, index: int32, j: int32, at: float32, age: float32,
): void {
	const key: uint32 = mix(
		mix(mix(sys.systemSeed, index as uint32), sys.cycle as uint32), j as uint32,
	);
	if (!(unitDraw(key, DRAW_BURST) < sys.asset.emission.bursts[index].probability)) { return; }
	const duration: float32 = sys.asset.main.duration;
	const atN: float32 = saturate(at / duration);
	const count: float32 = sys.curves.burstCounts[index].evaluate(
		atN, unitDraw(key, DRAW_BURST_COUNT),
	);
	const n: int32 = Math.round(count) as int32;
	if (n <= 0) { return; }
	emitRun(sys, {
		due: vec4f(age, 0.0, age, 0.0), cycle: vec4f(n as float32, 0.0, duration, atN),
		place: vec4f(0.0, n as float32, 0.0, 0.0),
	});
}
