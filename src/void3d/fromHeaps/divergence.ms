import { EmitterState, ParticleValue, ShapeKind, ValueKind } from "./state";
import { drawsRandom, isZero, sampledKind, timeIndependent } from "./value";

export enum HeapsDivergence {
	EmissionCeil,
	SpawnAge,
	ShapeDistribution,
	ConeAsApex,
	SpeedScalesForces,
	DampingReachesSpeed,
	ForceTimeAxis,
	ForceSharedDraw,
	GravityFollowsWorld,
	GradientSampled,
	ValueSampled,
	RotationIntegrated,
	FrameBoundary,
	// Every particle draws from its own hash, where Heaps draws from one stream in order, so a
	// random value or a shape position matches Heaps in distribution, not per particle.
	RandomStream,
	// A system that does not loop stops its clock at its duration; Heaps' clock keeps counting.
	OneShotClock,
}

function randomCount(a: ParticleValue, b: ParticleValue, c: ParticleValue): int32 {
	return (a.drawsRandom() ? 1 : 0) + (b.drawsRandom() ? 1 : 0) + (c.drawsRandom() ? 1 : 0);
}

// What the lowering of `state` cannot carry exactly, by name.
export function divergences(this state: EmitterState): BitSet<HeapsDivergence> {
	let found: BitSet<HeapsDivergence> = 0 as BitSet<HeapsDivergence>;
	const f = state.force;
	const forced: boolean = !(f.x.isZero() && f.y.isZero() && f.z.isZero());
	const emits: boolean = !state.emitRate.isZero();
	if (emits) { found = found.incl(HeapsDivergence.EmissionCeil); }
	if (emits || state.bursts.length > 0) { found = found.incl(HeapsDivergence.SpawnAge); }
	const spread: boolean = match (state.shape.kind) {
		ShapeKind.Sphere | ShapeKind.Disc => !state.emitFromShell,
		ShapeKind.Box => state.emitFromShell,
		ShapeKind.Line | ShapeKind.Cone | ShapeKind.Point | ShapeKind.Ring => false,
	};
	if (spread) { found = found.incl(HeapsDivergence.ShapeDistribution); }
	const apex: boolean = match (state.shape.kind) {
		ShapeKind.Cone => !(state.shape.radius.isZero() && state.shape.angle.isZero()),
		_ => false,
	};
	if (apex) { found = found.incl(HeapsDivergence.ConeAsApex); }
	if (!state.speed.timeIndependent() && (forced || !state.gravity.isZero())) {
		found = found.incl(HeapsDivergence.SpeedScalesForces);
	}
	if (!state.damping.isZero() && !state.speed.isZero()) {
		found = found.incl(HeapsDivergence.DampingReachesSpeed);
	}
	if (!(f.x.timeIndependent() && f.y.timeIndependent() && f.z.timeIndependent())) {
		found = found.incl(HeapsDivergence.ForceTimeAxis);
	}
	if (randomCount(f.x, f.y, f.z) > 1) { found = found.incl(HeapsDivergence.ForceSharedDraw); }
	if (state.emitLocal && !state.gravity.isZero()) {
		found = found.incl(HeapsDivergence.GravityFollowsWorld);
	}
	const lightSampled: boolean = state.light.kind != ValueKind.Const
		&& !(state.colors.length == 0 && state.light.kind == ValueKind.Linear);
	const alphaSampled: boolean =
		state.alpha.kind != ValueKind.Const && state.alpha.kind != ValueKind.Linear;
	if (lightSampled || alphaSampled) { found = found.incl(HeapsDivergence.GradientSampled); }
	const sampled: boolean = state.emitRate.sampledKind() || state.life.sampledKind()
		|| state.speed.sampledKind() || state.initialSpeed.sampledKind() || state.size.sampledKind()
		|| state.ratio.sampledKind() || state.gravity.sampledKind() || f.x.sampledKind()
		|| f.y.sampledKind() || f.z.sampledKind() || state.damping.sampledKind()
		|| state.rotation.sampledKind() || state.turbulence.influence.sampledKind();
	if (sampled) { found = found.incl(HeapsDivergence.ValueSampled); }
	if (!state.rotation.timeIndependent()) {
		found = found.incl(HeapsDivergence.RotationIntegrated);
	}
	if (state.frame !== null) { found = found.incl(HeapsDivergence.FrameBoundary); }
	const frame: ParticleValue | null = state.frame;
	const draws: boolean = state.shape.kind != ShapeKind.Point || state.randomDir
		|| state.emitRate.drawsRandom() || state.life.drawsRandom() || state.speed.drawsRandom()
		|| state.initialSpeed.drawsRandom() || state.size.drawsRandom() || state.ratio.drawsRandom()
		|| state.rotation.drawsRandom() || state.gravity.drawsRandom()
		|| randomCount(f.x, f.y, f.z) > 0
		|| state.damping.drawsRandom() || state.light.drawsRandom() || state.alpha.drawsRandom()
		|| (frame !== null && frame.drawsRandom());
	if (draws) { found = found.incl(HeapsDivergence.RandomStream); }
	if (!state.loop) { found = found.incl(HeapsDivergence.OneShotClock); }
	return found;
}
