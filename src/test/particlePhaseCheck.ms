import { identity } from "../math/math3d";
import { ParticleSystemAsset } from "../particles/asset";
import { constantCurve } from "../particles/curve";
import { ParticleSystem, ParticleSystemError, playSystem, updateSystem, AGE } from "../particles/system";

// Godot's restart phase (particles.glsl:389-399 at f62fdbde): slot i restarts at
// (i + randomness * hash) / amount of a cycle, so each spawn moves later by up to `randomness` of
// the spacing between spawns, never past the next one.

const STEP: float64 = 1.0 / 60.0;
const RATE: float32 = 10.0;

function jittered(randomness: float32): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.duration = 100.0;
	a.main.startLifetime = constantCurve(100.0);
	a.main.startSpeed = constantCurve(0.0);
	a.main.maxParticles = 100;
	a.shape.enabled = false;
	a.emission.rateOverTime = constantCurve(RATE);
	a.emission.phaseRandomness = randomness;
	return a;
}

// Each live particle's spawn time after `frames` steps, oldest first.
function spawnTimes(randomness: float32, frames: int32): Vec<float32> {
	const made = ParticleSystem.create(jittered(randomness), 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = STEP;
	sys.clock.maxFrameTime = 1.0;
	playSystem(sys, identity());
	for (let k = 0; k < frames; k++) {
		const done = updateSystem(sys, STEP, identity());
		if (!done.ok) { unreachable; }
	}
	const now: float32 = ((frames as float64) * STEP) as float32;
	let times: Vec<float32> = [];
	for (let i = 0; i < sys.count; i++) { times.push(now - sys.data[AGE * sys.stride + i]); }
	return times;
}

test "each spawn lands within its share of the spacing after its unjittered time, in order" {
	for (const r of [1.0, 0.5] as float32[]) {
		const times = spawnTimes(r, 120);
		assert times.length >= 18;
		let moved: int32 = 0;
		for (let j = 0; j < (times.length as int32); j++) {
			const at: float32 = times[j] * RATE;
			const unjittered: float32 = (j + 1) as float32;
			assert at >= unjittered - 1e-3 && at <= unjittered + r + 1e-3;
			if (at > unjittered + 1e-3) { moved = moved + 1; }
			if (j > 0) { assert times[j] >= times[j - 1]; }
		}
		assert moved > (times.length as int32) / 2;
	}
}

test "no randomness keeps the evenly spaced spawns" {
	const times = spawnTimes(0.0, 120);
	for (let j = 0; j < (times.length as int32); j++) {
		const d: float32 = times[j] * RATE - ((j + 1) as float32);
		assert d < 1e-3 && d > -1e-3;
	}
}

test "a randomness outside 0 to 1 is refused" {
	for (const r of [1.5, -0.1] as float32[]) {
		const made = ParticleSystem.create(jittered(r), 7);
		assert !made.ok && made.error == ParticleSystemError.PhaseRandomnessOutOfRange;
	}
}
