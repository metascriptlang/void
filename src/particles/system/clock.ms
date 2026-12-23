import { Vec3, Mat4, position } from "../../math/math3d";
import { EmitterVelocityMode } from "../asset";
import { StepClock, FrameSteps, ParticleSystem, DEFAULT_STEP } from "./state";
import { saturate } from "./values";

const PREWARM_MAX_STEP: float32 = 0.03;

// One cycle in equal steps of at most Unity's maximumParticleDeltaTime, whatever the fixed step
// (tests/unity/goldens/prewarm_rate10_life1); none without prewarm.
export function prewarmSteps(sys: ParticleSystem): FrameSteps {
	const duration: float32 = sys.asset.main.duration;
	const count: int32 = sys.asset.main.prewarm
		? Math.ceil((duration / PREWARM_MAX_STEP) as float64) as int32 : 0;
	const h: float64 = count > 0 ? (duration / (count as float32)) as float64 : 0.0;
	return { count, h, before: 0.0, dt: h };
}

// The steps a frame of `frameTime` seconds runs, carrying the rest of a fixed step in `clock`.
export function frameSteps(ref clock: StepClock, frameTime: float64): FrameSteps {
	const dt: float64 = frameTime > clock.maxFrameTime ? clock.maxFrameTime : frameTime;
	if (!(clock.fixedStep > 0.0)) {
		return { count: dt > 0.0 ? 1 : 0, h: dt, before: 0.0, dt: dt };
	}
	const h: float64 = clock.fixedStep;
	const before: float64 = clock.remainder;
	let pending: float64 = before + dt;
	let count: int32 = Math.floor(pending / h) as int32;
	if (count > clock.maxSubSteps) { count = clock.maxSubSteps; }
	pending = pending - (count as float64) * h;
	clock.remainder = pending < h ? pending : h;
	return { count: count, h: h, before: before, dt: dt };
}

// Starts a frame with the emitter moving to `world`: its velocity over the frame, its path for
// the frame's steps, and an empty event list.
export function beginFrame(ref sys: ParticleSystem, world: Mat4, frame: FrameSteps): void {
	if (!sys.placed) {
		sys.world = world;
		sys.placed = true;
	}
	sys.frameFrom = sys.world.position();
	sys.frameTo = world.position();
	sys.turbulenceTime = sys.turbulenceTime + frame.dt;
	const dt: float64 = frame.dt * (sys.asset.main.simulationSpeed as float64);
	if (sys.asset.main.emitterVelocityMode == EmitterVelocityMode.Custom) {
		sys.emitterVelocity = sys.asset.main.emitterVelocity;
	} else if (dt > 0.0) {
		sys.emitterVelocity = (sys.frameTo - sys.frameFrom).scaled((1.0 / dt) as float32);
	}
	sys.world = world;
	sys.events.length = 0;
}

// Puts the emitter where the frame's step `k` starts and ends along the frame; returns the
// seconds the step simulates.
export function enterStep(ref sys: ParticleSystem, frame: FrameSteps, k: int32): float64 {
	const start: float64 = (k as float64) * frame.h - frame.before;
	sys.stepFrom = sys.frameFrom.lerp(sys.frameTo, frameFraction(start, frame.dt));
	sys.stepTo = sys.frameFrom.lerp(sys.frameTo, frameFraction(start + frame.h, frame.dt));
	return frame.h * (sys.asset.main.simulationSpeed as float64);
}

function frameFraction(at: float64, dt: float64): float32 {
	if (!(dt > 0.0)) { return 1.0; }
	return saturate((at / dt) as float32);
}

// The emitter matrix `age` seconds before the end of the current step: the step's end moved back
// by the emitter velocity, which Inherit Velocity also reads, so a Custom velocity shifts a spawn
// of a static emitter too (tests/unity/goldens/tie_world_*).
export function emitterAt(sys: ParticleSystem, age: float32): Mat4 {
	const p: Vec3 = sys.stepTo - sys.emitterVelocity.scaled(age);
	return { ...sys.world, m41: p.x, m42: p.y, m43: p.z };
}

export function normalizedTime(sys: ParticleSystem): float32 {
	return saturate((sys.time / (sys.asset.main.duration as float64)) as float32);
}

// Seconds since the system began to play, its cycles counted.
export function moduleTime(sys: ParticleSystem): float32 {
	return ((sys.cycle as float64) * (sys.asset.main.duration as float64) + sys.time) as float32;
}

// The seconds between two points of a trail when every step records one.
export function trailStep(sys: ParticleSystem): float64 {
	return sys.clock.fixedStep > 0.0 ? sys.clock.fixedStep : DEFAULT_STEP;
}
