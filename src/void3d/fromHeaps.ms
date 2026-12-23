import {
	ParticleSystemAsset, SimulationSpace, ParticleSortMode, Burst,
} from "../particles/asset";
import { MinMaxCurve, constantCurve } from "../particles/curve";
import { lowerColor } from "./fromHeaps/color";
import { curveFor, sampledCurve } from "./fromHeaps/curves";
import { HeapsLoweringError, constantOf } from "./fromHeaps/loweringError";
import { lowerShape } from "./fromHeaps/shape";
import { EmitterState, ParticleValue, SortMode, ValueKind } from "./fromHeaps/state";
import { drawsRandom, isZero, slopeAt, timeIndependent, valueAt } from "./fromHeaps/value";

export {
	ValueKind, Converge, ParticleValue, SortMode, ShapeKind, EmitterShape, HeapsBurst,
	HeapsColorKey, ValueXYZ, Turbulence, EmitterState, HEAPS_GRAVITY, constant, defaults,
} from "./fromHeaps/state";
export { drawsRandom, evaluate } from "./fromHeaps/value";
export { HeapsLoweringError } from "./fromHeaps/loweringError";
export { HeapsDivergence, divergences } from "./fromHeaps/divergence";

const BURST_EDGE_BIAS: float64 = 3e-7;
const NO_SPEED_LIMIT: float32 = 1e30;

function burstSeconds(time: float64, duration: float64): float32 {
	return (time * duration * (1.0 - BURST_EDGE_BIAS)) as float32;
}

function lowerSpeed(
	ref a: ParticleSystemAsset, state: EmitterState,
): Result<void, HeapsLoweringError> {
	const speed: ParticleValue = state.speed;
	const initial: ParticleValue = state.initialSpeed;
	if (speed.kind == ValueKind.Const) {
		a.main.startSpeed = curveFor(initial, 1.0, speed.value);
		return Result.ok(null);
	}
	const start: float32 = try constantOf(initial, HeapsLoweringError.SpeedAndInitialSpeedBothVary);
	if (speed.timeIndependent()) {
		a.main.startSpeed = curveFor(speed, 1.0, start);
		return Result.ok(null);
	}
	a.main.startSpeed = constantCurve(1.0);
	a.velocityOverLifetime = {
		...a.velocityOverLifetime, enabled: true, speedModifier: curveFor(speed, 1.0, start),
	};
	return Result.ok(null);
}

function lowerRotation(
	ref a: ParticleSystemAsset, state: EmitterState,
): Result<void, HeapsLoweringError> {
	const angle: ParticleValue = state.rotation;
	if (angle.timeIndependent()) {
		a.main.startRotationZ = curveFor(angle, 1.0, 0.0);
		return Result.ok(null);
	}
	const life: float32 = try constantOf(state.life, HeapsLoweringError.RotationNotRepresentable);
	if (!(life > 0.0) || angle.drawsRandom()) {
		return Result.err(HeapsLoweringError.RotationNotRepresentable);
	}
	const perSecond: float64 = 1.0 / (life as float64);
	a.main.startRotationZ = constantCurve(valueAt(angle, 0.0) as float32);
	const spin: MinMaxCurve = match (angle.kind) {
		ValueKind.Linear => constantCurve((slopeAt(angle, 0.0) * perSecond) as float32),
		_ => sampledCurve(angle, true, perSecond, 0.0),
	};
	a.rotationOverLifetime = { ...a.rotationOverLifetime, enabled: true, z: spin };
	return Result.ok(null);
}

function lowerSize(
	ref a: ParticleSystemAsset, state: EmitterState, scale: float32,
): Result<void, HeapsLoweringError> {
	const size: ParticleValue = state.size;
	const ratio: ParticleValue = state.ratio;
	a.sizeOverLifetime.enabled = true;
	a.sizeOverLifetime.x = curveFor(size, scale, 0.0);
	if (ratio.kind == ValueKind.Const) {
		a.sizeOverLifetime.separateAxes = ratio.value != 1.0;
		a.sizeOverLifetime.y = curveFor(size, scale * ratio.value, 0.0);
		return Result.ok(null);
	}
	const fixed: float32 = try constantOf(size, HeapsLoweringError.SizeRatioNotRepresentable);
	a.sizeOverLifetime.separateAxes = true;
	a.sizeOverLifetime.y = curveFor(ratio, scale * fixed, 0.0);
	return Result.ok(null);
}

function lowerEmission(
	ref a: ParticleSystemAsset, state: EmitterState,
): Result<void, HeapsLoweringError> {
	a.emission.rateOverTime = curveFor(state.emitRate, 1.0, 0.0);
	let bursts: Vec<Burst> = [];
	for (const b of state.bursts) {
		if (!(b.time > 0.0 && b.time < 1.0)) {
			return Result.err(HeapsLoweringError.BurstOutsideCycle);
		}
		bursts.push({
			time: burstSeconds(b.time, state.globalLife), count: constantCurve(b.count as float32),
			cycleCount: 1, repeatInterval: 0.01, probability: 1.0,
		});
	}
	a.emission.bursts = bursts;
	return Result.ok(null);
}

function lowerForces(ref a: ParticleSystemAsset, state: EmitterState): void {
	const f = state.force;
	a.main.gravityModifier = curveFor(state.gravity, 1.0, 0.0);
	if (!(f.x.isZero() && f.y.isZero() && f.z.isZero())) {
		a.forceOverLifetime = {
			...a.forceOverLifetime, enabled: true,
			x: curveFor(f.x, 1.0, 0.0), y: curveFor(f.y, 1.0, 0.0),
			z: curveFor(f.z, 1.0, 0.0), space: a.main.simulationSpace,
		};
	}
	if (!state.damping.isZero()) {
		a.limitVelocityOverLifetime = {
			...a.limitVelocityOverLifetime, enabled: true, limit: constantCurve(NO_SPEED_LIMIT),
			drag: curveFor(state.damping, 1.0, 0.0), multiplyDragByParticleSize: false,
			multiplyDragByParticleVelocity: false,
		};
	}
	const t = state.turbulence;
	if (t.enabled && t.noiseStrength > 0.0) {
		a.turbulence = {
			enabled: true, noiseStrength: t.noiseStrength, noiseScale: t.noiseScale,
			noiseSpeed: t.noiseSpeed, noiseSpeedRandom: t.noiseSpeedRandom,
			influence: curveFor(t.influence, 1.0, 0.0),
		};
	}
}

function sortModeOf(mode: SortMode): ParticleSortMode {
	return match (mode) {
		SortMode.Front => ParticleSortMode.OldestInFront,
		SortMode.Back => ParticleSortMode.YoungestInFront,
		SortMode.Sort => ParticleSortMode.Depth,
		SortMode.InvSort => ParticleSortMode.DepthReverse,
	};
}

export function fromHeaps(state: EmitterState): Result<ParticleSystemAsset, HeapsLoweringError> {
	if (state.maxParts <= 0) { return Result.err(HeapsLoweringError.NoCapacity); }
	if (!(state.globalLife > 0.0)) { return Result.err(HeapsLoweringError.NonPositiveLife); }
	if (state.frame !== null && state.frameCount <= 0) {
		return Result.err(HeapsLoweringError.NoFrames);
	}
	const globalSpeed: float32 =
		try constantOf(state.globalSpeed, HeapsLoweringError.GlobalSpeedNotConstant);
	if (globalSpeed < 0.0) { return Result.err(HeapsLoweringError.NegativeGlobalSpeed); }
	const globalSize: float32 =
		try constantOf(state.globalSize, HeapsLoweringError.GlobalSizeNotConstant);
	let a = ParticleSystemAsset.defaults();
	a.main.loop = state.loop;
	a.main.duration = state.globalLife as float32;
	a.main.simulationSpeed = globalSpeed;
	a.main.maxParticles = state.maxParts;
	a.main.simulationSpace = state.emitLocal ? SimulationSpace.Local : SimulationSpace.World;
	a.main.startLifetime = curveFor(state.life, 1.0, 0.0);
	a.renderer.sortMode = sortModeOf(state.sortMode);
	const _emission = try lowerEmission(a, state);
	const _shape = try lowerShape(a, state);
	const _speed = try lowerSpeed(a, state);
	const _rotation = try lowerRotation(a, state);
	const _size = try lowerSize(a, state, globalSize);
	const _color = try lowerColor(a, state);
	lowerForces(a, state);
	if (state.frame !== null) {
		a.textureSheetAnimation = {
			...a.textureSheetAnimation, enabled: true, numTilesX: state.frameCount, numTilesY: 1,
			frameOverTime: curveFor(state.frame, 1.0, 0.0),
		};
	}
	return Result.ok(a);
}
