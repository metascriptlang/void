import { Vec3, vec3, identity } from "../math/math3d";
import { ParticleSystemAsset } from "../particles/asset";
import { constantCurve } from "../particles/curve";
import { NoiseDrift, curlNoise, noiseDirection, noiseDrift, noiseField, shaderNoiseScale, turbulenceDirection, turbulenceDrift } from "../particles/noise";
import { NOISE_RANGE, noiseRanges } from "../particles/noiseFanOut";
import { NoiseRead, noisePositions, noiseRange } from "../particles/noiseRange";
import { computeModule } from "../shader/descriptor";
import { glslComputeIr } from "../shader/emit";
import { Vec3u, Vec4f, access, binding, builtin, vec3f, vec4f } from "../shader/std";
import {
	ParticleSystem, ParticleSystemError, playSystem, updateSystem, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z,
} from "../particles/system";
import { EmitterState, ShapeKind, constant, fromHeaps } from "../void3d/fromHeaps";

// Godot's turbulence (particle_process_material.cpp:1039-1062 at f62fdbde), one particle at a time:
//   vel_infl = clamp(turb_influence * influence_over_life, 0, 1)
//   VELOCITY = mix(VELOCITY, normalize(noise_direction) * |VELOCITY| * (1 + (1 - vel_infl) * 0.2), vel_infl)
// with noise_direction = get_noise_direction(TRANSFORM[3].xyz) at the frame's TIME (cpp:474-481).

const STEP: float64 = 1.0 / 60.0;

function near(a: float32, b: float32): boolean {
	const d: float32 = a - b;
	return d < 1e-4 && d > -1e-4;
}

function nearVec(a: Vec3, b: Vec3): boolean {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z);
}

function turbulent(influence: float32, gravity: float32): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.duration = 100.0;
	a.main.startLifetime = constantCurve(100.0);
	a.main.startSpeed = constantCurve(2.0);
	a.main.gravityModifier = constantCurve(gravity);
	a.shape.enabled = false;
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{ time: 0.0, count: constantCurve(1.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	a.turbulence = {
		enabled: true, noiseStrength: 0.5, noiseScale: 5.0, noiseSpeed: vec3(0.3, 0.1, 0.2),
		noiseSpeedRandom: 0.2, influence: constantCurve(influence),
	};
	return a;
}

function started(asset: ParticleSystemAsset): ParticleSystem {
	const made = ParticleSystem.create(asset, 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = STEP;
	sys.clock.maxFrameTime = 1.0;
	playSystem(sys, identity());
	const born = updateSystem(sys, STEP, identity());
	if (!born.ok || sys.count != 1) { unreachable; }
	return sys;
}

function frame(ref sys: ParticleSystem, seconds: float64): void {
	const done = updateSystem(sys, seconds, identity());
	if (!done.ok) { unreachable; }
}

function positionOf(sys: ParticleSystem): Vec3 {
	return vec3(sys.data[POS_X * sys.stride], sys.data[POS_Y * sys.stride], sys.data[POS_Z * sys.stride]);
}

function velocityOf(sys: ParticleSystem): Vec3 {
	return vec3(sys.data[VEL_X * sys.stride], sys.data[VEL_Y * sys.stride], sys.data[VEL_Z * sys.stride]);
}

function towardAt(sys: ParticleSystem, at: Vec3): Vec3 {
	const t = sys.asset.turbulence;
	return noiseDirection(at, t.noiseStrength, shaderNoiseScale(t.noiseScale),
		turbulenceDrift(sys.turbulenceTime, t.noiseSpeed, t.noiseSpeedRandom));
}

function godotMix(v: Vec3, toward: Vec3, k: float32): Vec3 {
	return v.scaled(1.0 - k) + toward.scaled(v.length() * (1.0 + (1.0 - k) * 0.2) * k);
}

test "a step turns the velocity toward the noise direction by the influence, as Godot's mix does" {
	for (const k of [1.0, 0.5, 0.1] as float32[]) {
		let sys = started(turbulent(k, 0.0));
		const at: Vec3 = positionOf(sys);
		const before: Vec3 = velocityOf(sys);
		frame(sys, STEP);
		assert nearVec(velocityOf(sys), godotMix(before, towardAt(sys, at), k));
	}
}

test "at full influence the speed is kept, and below it the speed grows by up to a fifth" {
	let full = started(turbulent(1.0, 0.0));
	const fullBefore: float32 = velocityOf(full).length();
	frame(full, STEP);
	assert near(velocityOf(full).length(), fullBefore);
	let none = started(turbulent(0.0, 0.0));
	const noneBefore: Vec3 = velocityOf(none);
	frame(none, STEP);
	assert nearVec(velocityOf(none), noneBefore);
}

test "gravity is added before the turn, as Godot's forces come first" {
	let sys = started(turbulent(0.5, 1.0));
	const at: Vec3 = positionOf(sys);
	const fallen: Vec3 = velocityOf(sys) + sys.gravity.scaled(STEP as float32);
	frame(sys, STEP);
	assert nearVec(velocityOf(sys), godotMix(fallen, towardAt(sys, at), 0.5));
}

test "every step of one frame reads the same TIME, which moves once per frame" {
	let sys = started(turbulent(0.5, 0.0));
	const timeBefore: float64 = sys.turbulenceTime;
	const p0: Vec3 = positionOf(sys);
	const v0: Vec3 = velocityOf(sys);
	frame(sys, 2.0 * STEP);
	assert near((sys.turbulenceTime - timeBefore) as float32, (2.0 * STEP) as float32);
	const v1: Vec3 = godotMix(v0, towardAt(sys, p0), 0.5);
	const p1: Vec3 = p0 + v1.scaled(STEP as float32);
	assert nearVec(velocityOf(sys), godotMix(v1, towardAt(sys, p1), 0.5));
}

test "a turbulence with no noise strength is refused, where Godot normalizes a zero direction" {
	let a = turbulent(0.5, 0.0);
	a.turbulence.noiseStrength = 0.0;
	const made = ParticleSystem.create(a, 7);
	assert !made.ok && made.error == ParticleSystemError.TurbulenceWithoutStrength;
}

test "a Heaps state's Godot turbulence lowers onto the turbulence module, not onto Noise" {
	let s: EmitterState = {
		...EmitterState.defaults(), shape: { kind: ShapeKind.Point }, emitRate: constant(8.0),
		speed: constant(0.0), life: constant(100.0), maxParts: 100,
	};
	s.turbulence = { ...s.turbulence, enabled: true, noiseStrength: 0.5, noiseScale: 5.0 };
	const lowered = fromHeaps(s);
	if (!lowered.ok) { unreachable; }
	const a = lowered.value;
	assert a.turbulence.enabled && !a.noise.enabled;
	assert near(a.turbulence.noiseStrength, 0.5) && near(a.turbulence.noiseScale, 5.0);
}

struct TurbulenceInput {
	@builtin(globalInvocationId) id: Vec3u;
}

struct TurbulenceCell {
	position: Vec4f;
	driftCell: Vec4f;
	driftFraction: Vec4f;
	direction: Vec4f;
}

struct TurbulenceBindings {
	@binding(0) @access(read_write) cells: TurbulenceCell[];
}

function turbulenceCs(input: TurbulenceInput, b: TurbulenceBindings): void {
	const p = b.cells[input.id.x].position;
	const drift: NoiseDrift = { cell: b.cells[input.id.x].driftCell, fraction: b.cells[input.id.x].driftFraction };
	const d = turbulenceDirection(vec3f(p.x, p.y, p.z), 1.0, 4.0, drift);
	b.cells[input.id.x].direction = vec4f(d.x, d.y, d.z, 0.0);
}

test "the turbulence field the CPU simulation steers by lowers to a compute kernel and runs as one on the CPU" {
	assert computeModule(glslComputeIr(turbulenceCs, [64, 1, 1]), []).ok;
	const drift = turbulenceDrift(0.5, vec3(1.0, 0.5, 0.25), 0.2);
	let b: TurbulenceBindings = {
		cells: [{ position: vec4f(0.3, -0.7, 1.1, 0.0), driftCell: drift.cell, driftFraction: drift.fraction, direction: vec4f(0.0) }],
	};
	turbulenceCs({ id: { x: 0, y: 0, z: 0 } }, b);
	const cpu: Vec3 = noiseDirection(vec3(0.3, -0.7, 1.1), 1.0, 4.0, drift);
	const d = b.cells[0].direction;
	assert d.x == cpu.x && d.y == cpu.y && d.z == cpu.z;
}

function unitAt(i: int32, k: int32): float32 {
	const h: uint32 = (((i * 7919 + k * 104729) as uint32) * 2654435761) >> 8;
	return (h as float32) / 16777216.0;
}

function randomPoint(i: int32): Vec4f {
	return vec4f(unitAt(i, 0) * 20.0, unitAt(i, 1) * 20.0, unitAt(i, 2) * 20.0, unitAt(i, 3));
}

// Mean cosine between the curl at a point and at the point `lag` along x.
function swirlCosine(lag: float32, drift: NoiseDrift): float64 {
	let sum = 0.0;
	for (let i = 0; i < 4000; i++) {
		const p = randomPoint(i);
		const a = curlNoise(p, 0.0, drift);
		const b = curlNoise(vec4f(p.x + lag, p.y, p.z, p.w), 0.0, drift);
		sum += (a.x * b.x + a.y * b.y + a.z * b.z) as float64;
	}
	return sum / 4000.0;
}

// Mean turn of the curl over 1e-4 along x, in radians.
function meanTurn(drift: NoiseDrift): float64 {
	let sum = 0.0;
	for (let i = 0; i < 2000; i++) {
		const p = randomPoint(i);
		const a = curlNoise(p, 0.0, drift);
		const b = curlNoise(vec4f(p.x + 0.0001, p.y, p.z, p.w), 0.0, drift);
		sum += Math.acos(Math.min(1.0, (a.x * b.x + a.y * b.y + a.z * b.z) as float64));
	}
	return sum / 2000.0;
}

// Godot's field measured 0.902 at 0.1 and 0.643 at 0.25 (ledger gpu-executor.md R10); the integer
// hash keeps the swirl that size.
test "the turbulence swirls keep the size Godot's field had" {
	const still = noiseDrift(0.0, 0.0, 0.0, 0.0);
	const near01 = swirlCosine(0.1, still);
	const near025 = swirlCosine(0.25, still);
	assert near01 > 0.87 && near01 < 0.95;
	assert near025 > 0.6 && near025 < 0.72;
}

test "the field stays as smooth after ten hours of drift as at the start" {
	const start = meanTurn(turbulenceDrift(0.0, vec3(0.3, 0.1, 0.2), 0.2));
	const late = meanTurn(turbulenceDrift(36000.0, vec3(0.3, 0.1, 0.2), 0.2));
	assert start < 0.002 && late < 0.002;
}

test "a drift across the 2^16 wrap of the lattice moves the field continuously" {
	const p = vec4f(0.4, 0.2, 0.7, 0.0);
	for (const w of [65535.9, 131071.9999, 131072.0, 262143.9999]) {
		const a = curlNoise(p, 0.0, noiseDrift(0.0, 0.0, 0.0, w));
		const b = curlNoise(p, 0.0, noiseDrift(0.0, 0.0, 0.0, w + 0.0002));
		assert a.x * b.x + a.y * b.y + a.z * b.z > 0.999;
	}
}

test "the threads read the same noise as one particle at a time" {
	const count: int32 = 5 * NOISE_RANGE + 77;
	const stride: int32 = count + 16;
	let columns: Vec<float32> = new Array(3 * stride);
	for (let i = 0; i < count; i++) {
		columns[POS_X * stride + i] = ((i % 211) as float32) * 0.37 - 30.0;
		columns[POS_Y * stride + i] = ((i % 97) as float32) * 0.11;
		columns[POS_Z * stride + i] = ((i % 31) as float32) * -1.7;
	}
	const drift: NoiseDrift = turbulenceDrift(2.5, vec3(0.3, 0.1, 0.2), 0.2);
	const steer: NoiseRead = { directions: true, strength: 1.5, scale: 2.25, octaves: vec4f(0.0, 0.0, 0.0, 0.0), quality: 0.0, drift };
	const field: NoiseRead = { directions: false, strength: 0.0, scale: 0.0, octaves: vec4f(0.5, 2.0, 0.5, 2.0), quality: 2.0, drift };
	for (const read of [steer, field]) {
		const ranges = noiseRanges(columns, stride, count, read);
		const walk = noiseRange(noisePositions(columns, stride, 0, count), read);
		let first: int32 = 0;
		for (const range of ranges) {
			const n: int32 = (range.length as int32) / 3;
			for (let k = 0; k < 3 * n; k++) { assert range[k] == walk[(k / n) * count + first + k % n]; }
			first += n;
		}
		assert ranges.length == 0 || first == count;
		for (let i = 0; i < count; i++) {
			const at: Vec3 = vec3(columns[POS_X * stride + i], columns[POS_Y * stride + i], columns[POS_Z * stride + i]);
			const v = noiseField(vec3f(at.x, at.y, at.z), read.octaves, read.quality, drift);
			const alone: Vec3 = read.directions ? noiseDirection(at, read.strength, read.scale, drift) : vec3(v.x, v.y, v.z);
			assert walk[i] == alone.x && walk[count + i] == alone.y && walk[2 * count + i] == alone.z;
		}
	}
}
