import {
	Vec3, vec3, Mat4, inverseAffine, transformDirection, position,
} from "../../math/math3d";
import { NoiseModule, SimulationSpace, TurbulenceModule } from "../asset";
import { BATCH } from "../curve";
import { noiseDrift, shaderNoiseScale, turbulenceDrift } from "../noise";
import { NoiseRead } from "../noiseRange";
import { Vec4f, vec4f } from "../../shader/std";
import {
	conformSphere, forceFieldRows, readsDistanceField, sdfPull, sdfRows, spherePull,
	vectorFieldRows,
} from "../collision";
import { ForceFieldRows, SdfRows, VectorFieldRows } from "../fieldBlock";
import { ParticleSystem } from "./state";
import { normalizedTime } from "./clock";

// The matrices that carry a direction between the module's space and the simulation's.
export struct Spaces {
	toWorld: Mat4;
	toLocal: Mat4;
	local: boolean;
}

export function intoSimulation(spaces: Spaces, moduleSpace: SimulationSpace, v: Vec3): Vec3 {
	if (spaces.local && moduleSpace == SimulationSpace.World) {
		return v.transformDirection(spaces.toLocal);
	}
	if (!spaces.local && moduleSpace == SimulationSpace.Local) {
		return v.transformDirection(spaces.toWorld);
	}
	return v;
}

export function outOfSimulation(spaces: Spaces, moduleSpace: SimulationSpace, v: Vec3): Vec3 {
	if (spaces.local && moduleSpace == SimulationSpace.World) {
		return v.transformDirection(spaces.toWorld);
	}
	if (!spaces.local && moduleSpace == SimulationSpace.Local) {
		return v.transformDirection(spaces.toLocal);
	}
	return v;
}

// What the modules of a step read, the same for every particle.
export struct MotionStep {
	h: float32;
	spaces: Spaces;
	emitterN: float32;
	// In the simulation's space, as the emitter's place is.
	gravity: Vec3;
	origin: Vec3;
	turbulence: NoiseRead;
	field: NoiseRead;
	forces: Vec<ForceFieldRows>;
	flow: VectorFieldRows;
	sphere: Vec4f;
	toSphere: Vec4f;
	sdf: SdfRows;
	toSdf: Vec4f;
}

export function motionStep(sys: Borrow<ParticleSystem>, h: float32): MotionStep {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const spaces: Spaces = { toWorld: sys.world, toLocal: sys.world.inverseAffine(), local };
	const forces: Vec<ForceFieldRows> = sys.asset.externalForces.enabled
		? forceFieldRows(sys.forceFields, sys.asset.externalForces.influenceMask) : [];
	return {
		h, spaces, emitterN: normalizedTime(sys),
		gravity: local ? sys.gravity.transformDirection(spaces.toLocal) : sys.gravity,
		origin: local ? vec3(0.0, 0.0, 0.0) : sys.world.position(),
		turbulence: turbulenceRead(sys.asset.turbulence, sys.turbulenceTime),
		field: fieldRead(sys.asset.noise, sys.noiseOffset, sys.noiseScroll), forces,
		flow: vectorFieldRows(sys.asset.vectorField, sys.vectorField),
		sphere: conformSphere(sys.asset.conformToSphere),
		toSphere: spherePull(sys.asset.conformToSphere),
		sdf: sdfRows(readsDistanceField(sys.asset), sys.distanceField),
		toSdf: sdfPull(sys.asset.conformToSdf),
	};
}

function turbulenceRead(t: Borrow<TurbulenceModule>, time: float64): NoiseRead {
	return {
		directions: true, strength: t.noiseStrength, scale: shaderNoiseScale(t.noiseScale),
		octaves: vec4f(0.0, 0.0, 0.0, 0.0), quality: 0.0,
		drift: turbulenceDrift(time, t.noiseSpeed, t.noiseSpeedRandom),
	};
}

function fieldRead(n: Borrow<NoiseModule>, offset: float32, scroll: float64): NoiseRead {
	return {
		directions: false, strength: 0.0, scale: 0.0,
		octaves: vec4f(n.frequency, n.octaveCount as float32, n.octaveMultiplier, n.octaveScale),
		quality: (n.quality as int32) as float32,
		drift: noiseDrift(offset as float64, 0.0, 0.0, scroll),
	};
}

// A batch of particles as a step's modules move them; their places and velocities are AxesBatch
// beside it, so that no call reads one of its arrays while it writes another.
export struct MotionBatch {
	seeds: uint32[BATCH];
	// The seconds of the step a particle lives, and the age fraction the modules read.
	dts: float32[BATCH];
	tNs: float32[BATCH];
	lifetimes: float32[BATCH];
	sizes: float32[BATCH];
	// The share of gravity each feels, and what speedModifier makes of its displacement.
	falls: float32[BATCH];
	scales: float32[BATCH];
}

export function motionBatch(): MotionBatch {
	return {
		seeds: [0], dts: [0.0], tNs: [0.0], lifetimes: [0.0], sizes: [0.0], falls: [0.0],
		scales: [0.0],
	};
}
