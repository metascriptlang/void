import { NoiseDrift, noiseDrift } from "../noise";
import { mix } from "../curve";
import { AxisRows, StepSpawns } from "../spawnRun";
import { Vec3f, Vec4f, vec2i, vec2u, vec4f } from "../../shader/std";

// One step's inputs, the same for every particle, as the vec4 rows a GL uniform block carries.
// A count rides a float exactly below 2^24; a 32-bit word rides as two 16-bit halves.
export struct SimParams {
	// xyz scene gravity, w the step in seconds.
	gravity: Vec4f;
	// x strength, y shader scale (shaderNoiseScale), z influence when it is a constant, w the
	// emitter's time over its duration.
	turbulence: Vec4f;
	// The turbulence field's NoiseDrift at the frame's TIME: its whole cells, then the rest.
	driftCell: Vec4f;
	driftFraction: Vec4f;
	// The Noise module's NoiseDrift at its scroll so far.
	noiseCell: Vec4f;
	noiseFraction: Vec4f;
	// x column stride, y capacity, z the spawns of the dispatch, w unused.
	counts: Vec4f;
	// The spawns before the dispatch (xy) and the system's seed (zw), each as low and high halves.
	words: Vec4f;
	// The table rows of the system's curves (simTables.ms SimCurves); start's x is the events the
	// step records (gpuEvents.ms), its y the ribbons a newborn joins one of.
	start: Vec4f;
	looks: Vec4f;
	motion: Vec4f;
	speedLooks: Vec4f;
	modules: Vec4f;
	// xyz the emitter in the simulation's space, w the step's number for a draw made anew each
	// step.
	origin: Vec4f;
	// xyz the velocity a particle inherits, w where the emitter's speed lies in
	// lifetimeByEmitterSpeed's range.
	emitter: Vec4f;
	// Turns a direction of the other space into the simulation's, and back.
	acrossX: Vec4f;
	acrossY: Vec4f;
	acrossZ: Vec4f;
	backX: Vec4f;
	backY: Vec4f;
	backZ: Vec4f;
}

// What the app sets for one step; packed into SimParams by simParams.
export struct SimStep {
	gravity: Vec3f;
	dt: float32;
	// x strength, y shader scale, z influence, w the emitter's time over its duration.
	turbulence: Vec4f;
	// Godot's TIME for turbulence: the frame's total time.
	turbulenceTime: float64;
	// xyz the field's drift per second, w its random speed.
	turbulenceSpeed: Vec4f;
	// The Noise module's place in its field: the system's offset and its scroll so far.
	noiseOffset: float64;
	noiseScroll: float64;
	spawns: StepSpawns;
	systemSeed: uint32;
	// The sum of the EVENT_ kinds a sub-emitter waits for, 0 without one.
	events: int32;
	// How many ribbons the system's trails join, 0 without ribbons.
	ribbons: int32;
	// The rows of the system's SimCurves.
	start: Vec4f;
	looks: Vec4f;
	motion: Vec4f;
	speedLooks: Vec4f;
	modules: Vec4f;
	origin: Vec3f;
	stepIndex: uint32;
	emitter: Vec4f;
	// From the space the system does not simulate in to the one it does, and back.
	across: AxisRows;
	back: AxisRows;
}

// A cell of the column buffer and a word of a list, as a storage array's element.
export struct Column {
	v: float32;
}

export struct Word {
	v: uint32;
}

// Counts past this lose exactness in a float row.
export const SIM_COUNT_LIMIT: uint32 = 16777216;

function exact(name: string, v: uint32): float32 {
	if (v >= SIM_COUNT_LIMIT) {
		throw new Error(
			`simParams: ${name} ${v} is past ${SIM_COUNT_LIMIT}, `
				+ "the largest a float row carries exactly",
		);
	}
	return v as float32;
}

export function simParams(
	step: SimStep, stride: uint32, capacity: uint32, spawnBase: uint32, spawnCount: uint32,
): SimParams {
	const t: float64 = step.turbulenceTime;
	const drift: NoiseDrift = noiseDrift(
		t * step.turbulenceSpeed.x, t * step.turbulenceSpeed.y, t * step.turbulenceSpeed.z,
		t * step.turbulenceSpeed.w,
	);
	const noise: NoiseDrift = noiseDrift(step.noiseOffset, 0.0, 0.0, step.noiseScroll);
	return {
		gravity: vec4f(step.gravity.x, step.gravity.y, step.gravity.z, step.dt),
		turbulence: step.turbulence,
		driftCell: drift.cell,
		driftFraction: drift.fraction,
		noiseCell: noise.cell,
		noiseFraction: noise.fraction,
		counts: vec4f(
			exact("stride", stride), exact("capacity", capacity), exact("spawnCount", spawnCount),
			0.0,
		),
		words: vec4f(
			(spawnBase & 0xFFFF) as float32, (spawnBase >> 16) as float32,
			(step.systemSeed & 0xFFFF) as float32, (step.systemSeed >> 16) as float32,
		),
		start: vec4f(step.events as float32, step.ribbons as float32, step.start.z, step.start.w),
		looks: step.looks,
		motion: step.motion,
		speedLooks: step.speedLooks,
		modules: step.modules,
		emitter: step.emitter,
		origin: vec4f(step.origin, (step.stepIndex % SIM_COUNT_LIMIT) as float32),
		acrossX: step.across.x,
		acrossY: step.across.y,
		acrossZ: step.across.z,
		backX: step.back.x,
		backY: step.back.y,
		backZ: step.back.z,
	};
}

function count(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

export function simStride(s: SimParams): uint32 { return count(s.counts.x); }
export function simCapacity(s: SimParams): uint32 { return count(s.counts.y); }
export function simSpawnCount(s: SimParams): uint32 { return count(s.counts.z); }

// The spawns before the dispatch.
export function spawnBase(s: SimParams): uint32 {
	return count(s.words.x) | (count(s.words.y) << 16);
}

export function spawnSeed(s: SimParams, k: uint32): uint32 {
	const base: uint32 = spawnBase(s);
	const seed: uint32 = count(s.words.z) | (count(s.words.w) << 16);
	return mix(seed, base + k + 1);
}
