import {
	Vec3, vec3, Mat4, identity, inverseAffine, transformDirection, position,
} from "../../math/math3d";
import { MainModule, SimulationSpace, TurbulenceModule } from "../asset";
import { SimStep } from "../simBlocks";
import { SimCurves } from "../simTables";
import { CurveMode } from "../curve";
import { EmitterRows, axisRows, emitterRows } from "../spawnRun";
import { shaderNoiseScale } from "../noise";
import { vec3f, vec4f } from "../../shader/std";
import { emitterAt, normalizedTime } from "./clock";
import { stepRuns } from "./emission";
import { shapeOf } from "./spawn";
import { ParticleSystem } from "./state";
import { within, forBlock } from "./values";

export function simStepOf(
	sys: Borrow<ParticleSystem>, h: float32, looks: Borrow<SimCurves>, events: int32,
	ribbons: int32,
): SimStep {
	const main: Borrow<MainModule> = sys.asset.main;
	const swirl: Borrow<TurbulenceModule> = sys.asset.turbulence;
	const local: boolean = main.simulationSpace == SimulationSpace.Local;
	const toLocal: Mat4 = sys.world.inverseAffine();
	const g: Vec3 = (local ? sys.gravity.transformDirection(toLocal) : sys.gravity).scaled(
		main.gravityModifier.mode == CurveMode.Constant ? main.gravityModifier.scalar : 1.0,
	);
	const drift: Vec3 = local ? vec3(0.0, 0.0, 0.0) : sys.emitterVelocity;
	return {
		gravity: vec3f(g.x, g.y, g.z),
		dt: h,
		turbulence: swirl.enabled
			? vec4f(
				swirl.noiseStrength, shaderNoiseScale(swirl.noiseScale), swirl.influence.scalar,
				normalizedTime(sys),
			)
			: vec4f(0.0, 1.0, 0.0, normalizedTime(sys)),
		turbulenceTime: sys.turbulenceTime,
		turbulenceSpeed: vec4f(
			swirl.noiseSpeed.x, swirl.noiseSpeed.y, swirl.noiseSpeed.z, swirl.noiseSpeedRandom,
		),
		noiseOffset: sys.noiseOffset as float64,
		noiseScroll: sys.noiseScroll,
		spawns: {
			shape: shapeOf(sys), emitter: emitterOf(sys, local), runs: stepRuns,
		},
		systemSeed: sys.systemSeed,
		events, ribbons,
		start: looks.start,
		looks: looks.looks,
		motion: looks.motion,
		speedLooks: looks.speedLooks,
		modules: looks.modules,
		origin: local ? vec3f(0.0, 0.0, 0.0) : forBlock(sys.world.position()),
		stepIndex: sys.stepIndex,
		emitter: vec4f(
			drift.x, drift.y, drift.z,
			sys.asset.lifetimeByEmitterSpeed.enabled
				? within(sys.asset.lifetimeByEmitterSpeed.range, sys.emitterVelocity.length())
				: 0.0,
		),
		across: axisRows(local ? toLocal : sys.world),
		back: axisRows(local ? sys.world : toLocal),
	};
}

function emitterOf(sys: Borrow<ParticleSystem>, local: boolean): EmitterRows {
	const timers = vec4f(
		sys.arcPhase as float32, sys.asset.shape.arcSpeed.scalar, sys.radiusPhase as float32,
		sys.asset.shape.radiusSpeed.scalar,
	);
	if (local) { return emitterRows(identity(), vec3(0.0, 0.0, 0.0), timers); }
	return emitterRows(emitterAt(sys, 0.0), sys.emitterVelocity, timers);
}

// Counts the step's spawns, and ends a system whose last particle, `quiet` seconds after it, has
// died.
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
