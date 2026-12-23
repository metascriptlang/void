import { Vec3, vec3, Mat4 } from "../../math/math3d";
import {
	ParticleSystemAsset, SubEmitterType, ParticleCollider, ParticleVolume, ForceField, SimTarget,
} from "../asset";
import { ParticleColor, CompiledMinMaxCurve } from "../curve";
import { COLOR_A, COLOR_B, COLOR_G, COLOR_R } from "../columns";
import { CompiledCurves } from "../compiled";
import { Vec4f } from "../../shader/std";
import { SceneDepth } from "../sceneDepth";
import { TrailRings } from "../trailRing";

// How a system turns frame time into steps: whole fixed steps with the rest carried, or one
// step of the frame's length when `fixedStep` is 0.
export struct StepClock {
	fixedStep: float64;
	maxSubSteps: int32;
	// A longer frame is simulated as this long, so a stall never runs away.
	maxFrameTime: float64;
	remainder: float64;
}

export struct FrameSteps {
	count: int32;
	h: float64;
	// The remainder the frame started with and the frame's length after the clamp.
	before: float64;
	dt: float64;
}

export enum TriggerEvent {
	Inside,
	Outside,
	Enter,
	Exit,
}

// Something that happened to a particle during the update: what sub-emitters consume and what an
// app reads for collision messages and trigger callbacks. Valid until the next update.
export struct ParticleEvent {
	kind: SubEmitterType;
	trigger: TriggerEvent;
	// The Birth link that emitted it, else -1.
	link: int32;
	// Children to spawn for a Birth link's rate; -1 runs the child's bursts.
	count: int32;
	position: Vec3;
	// Where a Birth event's path started this step.
	from: Vec3;
	velocity: Vec3;
	normal: Vec3;
	// What a Collision met: its place in collision.planes, then in the system's colliders, or
	// SURFACE_SDF; -1 for the other events.
	collider: int32;
	color: ParticleColor;
	size: Vec3;
	rotation: Vec3;
	ageFraction: float32;
	// Seconds before the end of the step at which it happened.
	before: float32;
	seed: uint32;
}

// A Birth sub-emitter of this system: the child's rates, evaluated over the parent's age.
export struct BirthLink {
	rate: CompiledMinMaxCurve;
	distanceRate: CompiledMinMaxCurve;
}

export struct ParticleSystem {
	asset: ParticleSystemAsset;
	// The target that runs it, chosen once by create (simTarget.ms); never Auto.
	simTarget: SimTarget;
	// Its number among the GPU targets (gpuTarget.ms), from playSystem; -1 on the CPU target.
	gpuSim: int32;
	curves: CompiledCurves;
	data: Vec<float32>;
	seeds: Vec<uint32>;
	count: int32;
	capacity: int32;
	stride: int32;
	systemSeed: uint32;
	spawned: uint32;
	playing: boolean;
	emitting: boolean;
	// Seconds into the current cycle, in [0, duration].
	time: float64;
	cycle: int32;
	delayLeft: float64;
	emitCarry: float32;
	// The next rate spawn's index, which keys its phase jitter.
	rateIndex: uint32;
	distanceCarry: float64;
	stepIndex: uint32;
	clock: StepClock;
	// Scene gravity in world space; gravityModifier scales it.
	gravity: Vec3;
	world: Mat4;
	placed: boolean;
	frameFrom: Vec3;
	frameTo: Vec3;
	stepFrom: Vec3;
	stepTo: Vec3;
	emitterVelocity: Vec3;
	arcPhase: float64;
	radiusPhase: float64;
	noiseScroll: float64;
	noiseOffset: float32;
	// Godot's TIME for turbulence: the frame's total time, the same for every step of a frame.
	turbulenceTime: float64;
	ringIndex: int32;
	// Emission ended and the last particle died: the stop action is due.
	finished: boolean;
	// PerParticle trail points, sized when the system plays.
	trails: TrailRings;
	// Set by the app, in the system's simulation space: the colliders of World collision and the
	// force fields External Forces reads.
	colliders: Vec<ParticleCollider>;
	forceFields: Vec<ForceField>;
	// The textures the vectorField module and the distance-field modules read, placed by the app in
	// the same space. The GPU target reads their texels once, at the first step after playSystem.
	vectorField: ParticleVolume;
	distanceField: ParticleVolume;
	// What the app's camera last drew, for collision.depth and ShapeType.SceneDepth: set each frame
	// before the update.
	sceneDepth: SceneDepth;
	// placeSpawnMesh's mesh, PATCH_ROWS a patch, and how many times it was given.
	patches: Vec<Vec4f>;
	patchesAt: int32;
	// One bit per trigger collider the particle overlapped last step.
	inside: Vec<uint32>;
	// The KEPT_* columns, empty until a step needs them.
	kept: Vec<float32>;
	events: Vec<ParticleEvent>;
	births: Vec<BirthLink>;
	// Whether anything consumes Death, Collision and Trigger events; the effect sets these.
	wantDeath: boolean;
	wantCollision: boolean;
	wantTrigger: boolean;
	// Whether a parent's events bear its particles, so the GPU target keeps a list of them.
	bears: boolean;
}

export const DEFAULT_STEP: float64 = 1.0 / 60.0;

export function column(this sys: ParticleSystem, c: int32): int32 {
	return c * sys.stride;
}

export function isAlive(this sys: ParticleSystem): boolean {
	return sys.playing || sys.count > 0;
}

@inline export function put(ref sys: ParticleSystem, c: int32, i: int32, value: float32): void {
	sys.data[c * sys.stride + i] = value;
}

@inline export function get(sys: ParticleSystem, c: int32, i: int32): float32 {
	return sys.data[c * sys.stride + i];
}

// The three columns from `c` on, one an axis.
@inline export function putAxes(ref sys: ParticleSystem, c: int32, i: int32, v: Vec3): void {
	put(sys, c, i, v.x);
	put(sys, c + 1, i, v.y);
	put(sys, c + 2, i, v.z);
}

@inline export function getAxes(sys: ParticleSystem, c: int32, i: int32): Vec3 {
	return vec3(get(sys, c, i), get(sys, c + 1, i), get(sys, c + 2, i));
}

// The colour a particle shows.
export function colorAt(sys: ParticleSystem, i: int32): ParticleColor {
	return {
		r: get(sys, COLOR_R, i), g: get(sys, COLOR_G, i), b: get(sys, COLOR_B, i),
		a: get(sys, COLOR_A, i),
	};
}
