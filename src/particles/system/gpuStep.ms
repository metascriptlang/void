import {
	Vec3, vec3, Mat4, identity, inverseAffine, transformDirection, position,
} from "../../math/math3d";
import { SimulationSpace } from "../asset";
import { SimStep } from "../simBlocks";
import { SimCurves } from "../simTables";
import { CurveMode } from "../curve";
import { axisRows, emitterRows } from "../spawnRun";
import { shaderNoiseScale } from "../noise";
import { vec3f, vec4f } from "../../shader/std";
import { emitterAt, normalizedTime } from "./clock";
import { stepRuns } from "./emission";
import { shapeOf } from "./spawn";
import { ParticleSystem } from "./state";
import { within, forBlock } from "./values";

export function simStepOf(ref sys: ParticleSystem, h: float32, looks: SimCurves, events: int32, ribbons: int32): SimStep {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const toLocal: Mat4 = sys.world.inverseAffine();
	const g: Vec3 = (local ? sys.gravity.transformDirection(toLocal) : sys.gravity)
		.scaled(sys.asset.main.gravityModifier.mode == CurveMode.Constant ? sys.asset.main.gravityModifier.scalar : 1.0);
	const timers = vec4f(
		sys.arcPhase as float32, sys.asset.shape.arcSpeed.scalar, sys.radiusPhase as float32, sys.asset.shape.radiusSpeed.scalar,
	);
	return {
		gravity: vec3f(g.x, g.y, g.z),
		dt: h,
		turbulence: sys.asset.turbulence.enabled ?
			vec4f(sys.asset.turbulence.noiseStrength, shaderNoiseScale(sys.asset.turbulence.noiseScale), sys.asset.turbulence.influence.scalar, normalizedTime(sys)) :
			vec4f(0.0, 1.0, 0.0, normalizedTime(sys)),
		turbulenceTime: sys.turbulenceTime,
		turbulenceSpeed: vec4f(sys.asset.turbulence.noiseSpeed.x, sys.asset.turbulence.noiseSpeed.y, sys.asset.turbulence.noiseSpeed.z, sys.asset.turbulence.noiseSpeedRandom),
		noiseOffset: sys.noiseOffset as float64,
		noiseScroll: sys.noiseScroll,
		spawns: {
			shape: shapeOf(sys),
			emitter: local ? emitterRows(identity(), vec3(0.0, 0.0, 0.0), timers) :
				emitterRows(emitterAt(sys, 0.0), sys.emitterVelocity, timers),
			runs: stepRuns,
		},
		systemSeed: sys.systemSeed,
		events: events,
		ribbons: ribbons,
		start: looks.start,
		looks: looks.looks,
		motion: looks.motion,
		speedLooks: looks.speedLooks,
		modules: looks.modules,
		origin: local ? vec3f(0.0, 0.0, 0.0) : forBlock(sys.world.position()),
		stepIndex: sys.stepIndex,
		emitter: vec4f(
			local ? 0.0 : sys.emitterVelocity.x, local ? 0.0 : sys.emitterVelocity.y, local ? 0.0 : sys.emitterVelocity.z,
			sys.asset.lifetimeByEmitterSpeed.enabled ? within(sys.asset.lifetimeByEmitterSpeed.range, sys.emitterVelocity.length()) : 0.0,
		),
		across: axisRows(local ? toLocal : sys.world),
		back: axisRows(local ? sys.world : toLocal),
	};
}

// Counts the step's spawns, and ends a system whose last particle, `quiet` seconds after it, has died.
export function endOfStep(ref sys: ParticleSystem, h: float32, quiet: float32): float32 {
	let births: float32 = 0.0;
	for (const run of stepRuns) { births = births + run.cycle.x; }
	sys.spawned = sys.spawned + (births as uint32);
	const still: float32 = stepRuns.length > 0 ? 0.0 : quiet + h;
	if (!sys.emitting && sys.playing && still > sys.curves.startLifetime.maxValue()) {
		sys.playing = false;
		sys.finished = true;
	}
	return still;
}
