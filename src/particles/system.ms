// One Unity particle system at runtime (docs/PARTICLES-SIM.md §1, §5, §6): the authored asset,
// its curves compiled once, and the live particles as columns. Time advances in fixed steps with
// a remainder, every random value is a hash of the particle's seed, so a system's columns are a
// pure function of its asset, seed and per-update inputs at any frame rate.

import { Vec3, Vec4, vec3, Mat4, identity, inverseAffine, transformDirection, position, translation } from "../math/math3d";
import {
	ParticleSystemAsset, SimulationSpace, RenderMode, RendererModule, MeshDistribution, MAX_MESHES,
	RingBufferMode, InheritVelocityMode, TextureSheetTimeMode, CustomDataMode,
	CustomDataStream, EmitterVelocityMode, Range, Burst, SubEmitterType, SubEmitterProperty,
	ParticleCollider, ParticleVolume, ForceField, ModuleUse, TriggerAction, CollisionType, TrailMode, ParticleSortMode, ShapeType, MainModule, NoiseModule, TextureSheetAnimationModule, TrailModule, SimTarget, noVolume} from "./asset";
import { SimTargetError, autoGpu, chooseSimTarget, deviceSimulates, gpuSimGap } from "./simTarget";
import {
	DRAW_COLOR, DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, DRAW_FORCE, DRAW_LIFETIME, DRAW_LIMIT, DRAW_SIZE, DRAW_SIZE_LIFE,
	DRAW_SIZE_SPEED, DRAW_SIZE_Y, DRAW_SIZE_Z, DRAW_SPEED, DRAW_TURBULENCE, DRAW_VELOCITY, DRAW_FRAME, DRAW_NOISE,
	DRAW_BIRTH, DRAW_BURST_COUNT, DRAW_GRAVITY, DRAW_LIFETIME_SPEED, DRAW_INHERIT, DRAW_ROTATION, DRAW_ROTATION_LIFE, DRAW_ROTATION_SPEED, DRAW_ROTATION_Y, DRAW_ROTATION_Z,
	DRAW_START_FRAME, NoisePush,
	SheetRows, SimParticle, dragBySize, dragged, limited, noisePush, orbitVelocity, rotationSign, sheetFrame, sheetTime, turned,
} from "./simBlocks";
import { sheetRows } from "./simTables";
export { DRAW_FLIP_U, DRAW_FLIP_V, DRAW_SUB_EMITTER } from "./simBlocks";
export { DRAW_FLIP_Z, DRAW_MESH } from "./meshBlock";
import {
	BATCH, ColorBatch, ParticleColor, CompiledMinMaxCurve, CurveMode, MinMaxGradient, evaluateBatch, unitDraw,
} from "./curve";
import { CompiledCurves, compileCurves } from "./compiled";
import { ShapeSample, ShapeSlot, inSimulation, onPlaced, sampleOf, sampleShape, shapeRows, spreadDirection } from "./shape";
import { SHAPE_MESH, ShapeRows, ShapeSpot, placedSpot } from "./shapeBlock";
import { SpawnMeshError, spawnPatches } from "./spawnMesh";
import { FIELD_STEPS, FieldSpot, PATCH_ROWS, Patch, fieldStart, fieldStep, patchDrawn, patchKept, patchSpot } from "./surfaceBlock";
import { SpawnRun, axisRows, emitterRows, runInstant } from "./spawnRun";
import { noiseDrift, shaderNoiseScale, turbulenceDrift } from "./noise";
import { NOISE_RANGE, noiseRanges } from "./noiseFanOut";
import { NoiseRead, noiseBatch } from "./noiseRange";
import { Vec3f, Vec4f, vec3f, vec4f } from "../shader/std";
import {
	colliderRows, conformSphere, cpuSimGap, forceFieldRows, overlaps, readsDistanceField, sampleVolume, sdfPull, sdfRows, sdfSide, sdfTexels,
	spherePull, surfaceRows, sweep, sweepSdf, vectorFieldRows, volumesPlaced,
} from "./collision";
import { Contact, DRAW_COLLISION, SURFACE_NONE, SweepPath, TriggerBits, collided, contactPoint, nearer, triggerBits } from "./collisionBlock";
import {
	DRAW_LINEAR_ACCELERATION, DRAW_RADIAL_ACCELERATION, DRAW_TANGENTIAL_ACCELERATION, ForceFieldRows, SdfRows,
	VectorFieldRows, accelerations, conformToSdf, conformToSphere, forceDraw, throughForceField, throughVectorField,
	vectorFieldPoint,
} from "./fieldBlock";
import { ModuleInput, particleModuleCount, runParticleModule } from "./particleModule";
import { SceneDepth, noSceneDepth } from "./sceneDepth";
import { TrailRings, recordsTrails, ringPoints } from "./trailRing";
import { DRAW_TRAIL, DRAW_TRAIL_LIFETIME, pointSeconds } from "./trailBlock";

export {
	POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME,
	START_SIZE_X, START_SIZE_Y, START_SIZE_Z, SIZE_X, SIZE_Y, SIZE_Z, ROT_X, ROT_Y, ROT_Z,
	START_R, START_G, START_B, START_A, COLOR_R, COLOR_G, COLOR_B, COLOR_A, FRAME, CUSTOM1_X,
	CUSTOM2_X, PENDING, BIRTH_CARRY, MAX_BIRTH_LINKS, RIBBON, PARTICLE_COLUMNS, columnStride,
} from "./columns";
import {
	POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME,
	START_SIZE_X, START_SIZE_Y, START_SIZE_Z, SIZE_X, SIZE_Y, SIZE_Z, ROT_X, ROT_Y, ROT_Z,
	START_R, START_G, START_B, START_A, COLOR_R, COLOR_G, COLOR_B, COLOR_A, FRAME, CUSTOM1_X,
	CUSTOM2_X, PENDING, BIRTH_CARRY, MAX_BIRTH_LINKS, RIBBON, PARTICLE_COLUMNS, COLUMN_PAD, columnStride,
} from "./columns";
export const MAX_TRIGGER_COLLIDERS: int32 = 32;

export enum ParticleSystemError {
	InvalidCurve,
	InvalidGradient,
	InvalidShape,
	NoCapacity,
	NonPositiveDuration,
	PrewarmNeedsLoop,
	PrewarmWithDelay,
	EmptyRange,
	EndlessBurst,
	NoTiles,
	NonFiniteStep,
	TooManyTriggerColliders,
	// Sub-emitter children splitting their parent's ribbon: not drawn yet.
	SplitSubEmitterRibbons,
	// Mesh render mode: no meshes, more than MAX_MESHES, a weight that is negative or not a
	// number, or weights that are all zero under NonUniformRandom.
	NoMeshes,
	TooManyMeshes,
	InvalidMeshWeight,
	ZeroMeshWeights,
	// EmissionModule.phaseRandomness outside 0 to 1, where jittered spawns would leave their order.
	PhaseRandomnessOutOfRange,
	// TurbulenceModule.noiseStrength of 0 or less, where Godot's direction is a normalized zero.
	TurbulenceWithoutStrength,
	// simTarget Gpu on a device or build with no compute (simTarget.ms).
	GpuTargetWithoutCompute,
	// simTarget Gpu for an asset with a part the GPU target does not run; gpuSimGap names it.
	GpuTargetCannotRun,
	// The CPU target for an asset with a part only the GPU runs; cpuSimGap (collision.ms) names it.
	CpuTargetCannotRun,
	// A module or the shape reads vectorField or distanceField, and the app placed no texture there, or
	// one whose texels do not fill it; or the shape is a mesh and placeSpawnMesh gave none.
	MissingVolume,
	// asset.modules names a number no particleModule declared.
	UnknownModule,
}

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
	// Its GPU target's state in gpuSims, from playSystem; -1 on the CPU target.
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
	// The textures the vectorField module and the distance-field modules read, placed by the app in the
	// same space. The GPU target reads their texels once, at the first step after playSystem.
	vectorField: ParticleVolume;
	distanceField: ParticleVolume;
	// What the app's camera last drew, for collision.depth and ShapeType.SceneDepth: set each frame before
	// the update.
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

// The salts of the per-particle draws: one stream per property, so adding a module never moves
// another module's values.
const DRAW_CUSTOM: uint32 = 26;
const DRAW_START_DELAY: uint32 = 40;
const DRAW_RATE: uint32 = 41;
const DRAW_BURST: uint32 = 42;
const DRAW_NOISE_OFFSET: uint32 = 44;
// Whether a particle carries a light, when the Lights module draws them at random.
export const DRAW_LIGHT: uint32 = 33;
// Which of a Mesh-mode renderer's meshes a particle draws, and its flip along z.
const DRAW_PHASE: uint32 = 48;

const DEFAULT_STEP: float64 = 1.0 / 60.0;

export { mix } from "./curve";
import { mix } from "./curve";

function saturate(v: float32): float32 {
	if (v < 0.0) { return 0.0; }
	if (v > 1.0) { return 1.0; }
	return v;
}

function fract(v: float32): float32 {
	return v - (Math.floor(v) as float32);
}

// Where `value` sits in `range`, as the by-speed modules sample their curves.
function within(range: Range, value: float32): float32 {
	return saturate((value - range.min) / (range.max - range.min));
}

function okRange(enabled: boolean, range: Range): boolean {
	return !enabled || range.max > range.min;
}

function gradientOk(value: MinMaxGradient): boolean {
	return value.validate().ok;
}

function streamOk(stream: CustomDataStream): boolean {
	return stream.mode != CustomDataMode.Color || gradientOk(stream.color);
}

function validateMeshes(renderer: Borrow<RendererModule>): Result<int32, ParticleSystemError> {
	if (renderer.renderMode != RenderMode.Mesh) { return Result.ok(1); }
	if (renderer.meshCount <= 0) { return Result.err(ParticleSystemError.NoMeshes); }
	if (renderer.meshCount > MAX_MESHES) { return Result.err(ParticleSystemError.TooManyMeshes); }
	let total: float32 = 0.0;
	for (let k = 0; k < renderer.meshCount; k++) {
		const weight: float32 = renderer.meshWeights[k];
		if (!Number.isFinite(weight) || weight < 0.0) {
			return Result.err(ParticleSystemError.InvalidMeshWeight);
		}
		total = total + weight;
	}
	if (renderer.meshDistribution == MeshDistribution.NonUniformRandom && !(total > 0.0)) {
		return Result.err(ParticleSystemError.ZeroMeshWeights);
	}
	return Result.ok(1);
}

// Refuses an asset the simulation cannot run as authored: Unity's editor rules, ranges a
// by-speed module divides by, and a burst that would fire every instant forever.
function validateAsset(asset: ParticleSystemAsset): Result<int32, ParticleSystemError> {
	const m: Borrow<MainModule> = asset.main;
	if (!(m.duration > 0.0)) { return Result.err(ParticleSystemError.NonPositiveDuration); }
	if (m.maxParticles <= 0 || m.maxParticles > 2147483647 / PARTICLE_COLUMNS - COLUMN_PAD) {
		return Result.err(ParticleSystemError.NoCapacity);
	}
	if (m.prewarm && !m.loop) { return Result.err(ParticleSystemError.PrewarmNeedsLoop); }
	if (m.prewarm && !(m.startDelay.scalar == 0.0 && m.startDelay.minScalar == 0.0)) {
		return Result.err(ParticleSystemError.PrewarmWithDelay);
	}
	if (!asset.shape.validate().ok) { return Result.err(ParticleSystemError.InvalidShape); }
	const jitter: float32 = asset.emission.phaseRandomness;
	if (!(jitter >= 0.0 && jitter <= 1.0)) { return Result.err(ParticleSystemError.PhaseRandomnessOutOfRange); }
	if (asset.turbulence.enabled && !(asset.turbulence.noiseStrength > 0.0)) {
		return Result.err(ParticleSystemError.TurbulenceWithoutStrength);
	}
	for (const burst of asset.emission.bursts) {
		if (burst.cycleCount != 1 && !(burst.repeatInterval > 0.0)) {
			return Result.err(ParticleSystemError.EndlessBurst);
		}
	}
	const rangesOk: boolean = okRange(asset.lifetimeByEmitterSpeed.enabled, asset.lifetimeByEmitterSpeed.range)
		&& okRange(asset.colorBySpeed.enabled, asset.colorBySpeed.range)
		&& okRange(asset.sizeBySpeed.enabled, asset.sizeBySpeed.range)
		&& okRange(asset.rotationBySpeed.enabled, asset.rotationBySpeed.range)
		&& okRange(asset.textureSheetAnimation.enabled
			&& asset.textureSheetAnimation.timeMode == TextureSheetTimeMode.Speed,
			asset.textureSheetAnimation.speedRange);
	if (!rangesOk) { return Result.err(ParticleSystemError.EmptyRange); }
	if (asset.trigger.enabled && (asset.trigger.colliders.length as int32) > MAX_TRIGGER_COLLIDERS) {
		return Result.err(ParticleSystemError.TooManyTriggerColliders);
	}
	for (const use of asset.modules) {
		if (use.module < 0 || use.module >= particleModuleCount()) { return Result.err(ParticleSystemError.UnknownModule); }
	}
	const sheet: Borrow<TextureSheetAnimationModule> = asset.textureSheetAnimation;
	if (sheet.enabled && (sheet.numTilesX <= 0 || sheet.numTilesY <= 0)) {
		return Result.err(ParticleSystemError.NoTiles);
	}
	const gradientsOk: boolean = gradientOk(m.startColor) && gradientOk(asset.colorOverLifetime.color)
		&& gradientOk(asset.trails.colorOverLifetime) && gradientOk(asset.trails.colorOverTrail)
		&& gradientOk(asset.colorBySpeed.color) && streamOk(asset.customData.first)
		&& streamOk(asset.customData.second);
	if (!gradientsOk) { return Result.err(ParticleSystemError.InvalidGradient); }
	if (asset.trails.enabled && asset.trails.mode == TrailMode.Ribbon && asset.trails.splitSubEmitterRibbons) {
		return Result.err(ParticleSystemError.SplitSubEmitterRibbons);
	}
	const meshes = validateMeshes(asset.renderer);
	if (!meshes.ok) { return meshes; }
	return Result.ok(1);
}

// A system ready to play: the asset checked, its curves compiled and its columns allocated.
export function create(
	this typeof ParticleSystem,
	asset: ParticleSystemAsset,
	seed: uint32,
): Result<ParticleSystem, ParticleSystemError> {
	const _valid = try validateAsset(asset);
	const compiled = compileCurves(asset);
	if (!compiled.ok) { return Result.err(ParticleSystemError.InvalidCurve); }
	const capacity: int32 = asset.main.maxParticles;
	const target = chooseSimTarget({
		asked: asset.simTarget,
		gap: asset.simTarget == SimTarget.Cpu ? "" : gpuSimGap(asset, compiled.value),
		cpuGap: cpuSimGap(asset),
		compute: asset.simTarget != SimTarget.Cpu && deviceSimulates(),
		autoGpu: autoGpu(),
		capacity,
	});
	if (!target.ok) {
		return Result.err(match (target.error) {
			SimTargetError.GpuWithoutCompute => ParticleSystemError.GpuTargetWithoutCompute,
			SimTargetError.GpuCannotRun => ParticleSystemError.GpuTargetCannotRun,
			SimTargetError.CpuCannotRun => ParticleSystemError.CpuTargetCannotRun,
		});
	}
	const stride: int32 = columnStride(capacity);
	const slotsHere: int32 = target.value == SimTarget.Gpu ? 0 : capacity;
	const cells: int32 = slotsHere > 0 ? stride * PARTICLE_COLUMNS : 0;
	let data: Vec<float32> = new Array(cells);
	for (let i = 0; i < cells; i++) { data[i] = 0.0; }
	let seeds: Vec<uint32> = new Array(slotsHere);
	let inside: Vec<uint32> = new Array(slotsHere);
	for (let i = 0; i < slotsHere; i++) {
		seeds[i] = 0;
		inside[i] = 0;
	}
	const systemSeed: uint32 = asset.main.useAutoRandomSeed ? seed : asset.main.randomSeed;
	return Result.ok({
		asset: asset,
		simTarget: target.value,
		gpuSim: -1,
		curves: compiled.value,
		data: data,
		seeds: seeds,
		count: 0,
		capacity: capacity,
		stride: stride,
		systemSeed: systemSeed,
		spawned: 0,
		playing: false,
		emitting: false,
		time: 0.0,
		cycle: 0,
		delayLeft: 0.0,
		emitCarry: 0.0,
		rateIndex: 0,
		distanceCarry: 0.0,
		stepIndex: 0,
		clock: { fixedStep: DEFAULT_STEP, maxSubSteps: 8, maxFrameTime: 0.1, remainder: 0.0 },
		gravity: vec3(0.0, -9.81, 0.0),
		world: identity(),
		placed: false,
		frameFrom: vec3(0.0, 0.0, 0.0),
		frameTo: vec3(0.0, 0.0, 0.0),
		stepFrom: vec3(0.0, 0.0, 0.0),
		stepTo: vec3(0.0, 0.0, 0.0),
		emitterVelocity: vec3(0.0, 0.0, 0.0),
		arcPhase: 0.0,
		radiusPhase: 0.0,
		noiseScroll: 0.0,
		noiseOffset: unitDraw(systemSeed, DRAW_NOISE_OFFSET) * 1000.0,
		turbulenceTime: 0.0,
		ringIndex: 0,
		finished: false,
		trails: TrailRings.create(0, 0),
		colliders: [],
		forceFields: [],
		vectorField: noVolume(),
		distanceField: noVolume(),
		patches: [],
		patchesAt: 0,
		sceneDepth: noSceneDepth(),
		inside: inside,
		kept: [],
		events: [],
		births: [],
		wantDeath: false,
		wantCollision: asset.collision.enabled && asset.collision.sendCollisionMessages,
		wantTrigger: false,
		bears: false,
	});
}

export function column(this sys: ParticleSystem, c: int32): int32 {
	return c * sys.stride;
}

export function isAlive(this sys: ParticleSystem): boolean {
	return sys.playing || sys.count > 0;
}

const PREWARM_MAX_STEP: float32 = 0.03;

// ParticleSystem.Play: starts a cycle from time 0, draws the start delay once, and prewarms.
export function playSystem(ref sys: ParticleSystem, world: Mat4): void {
	if (sys.simTarget != SimTarget.Gpu) {
		playOnCpu(sys, world);
		return;
	}
	closeGpuTarget(sys);
	openGpuTarget(sys);
	startPlaying(sys, world);
	const warm: FrameSteps = prewarmSteps(sys);
	for (let k = 0; k < warm.count; k++) {
		advanceEmitter(sys, warm.h);
		stepGpuTarget(sys, warm.h as float32);
	}
}

function playOnCpu(ref sys: ParticleSystem, world: Mat4): void {
	startPlaying(sys, world);
	const warm: FrameSteps = prewarmSteps(sys);
	for (let k = 0; k < warm.count; k++) {
		stepBy(sys, warm.h);
		runModules(sys, warm.h as float32);
	}
}

// One cycle in equal steps of at most Unity's maximumParticleDeltaTime, whatever the fixed step
// (tests/unity/goldens/prewarm_rate10_life1); none without prewarm.
export function prewarmSteps(sys: ParticleSystem): FrameSteps {
	const duration: float32 = sys.asset.main.duration;
	const count: int32 = sys.asset.main.prewarm ? Math.ceil((duration / PREWARM_MAX_STEP) as float64) as int32 : 0;
	const h: float64 = count > 0 ? (duration / (count as float32)) as float64 : 0.0;
	return { count, h, before: 0.0, dt: h };
}

export function startPlaying(ref sys: ParticleSystem, world: Mat4): void {
	sys.playing = true;
	sys.emitting = true;
	sys.finished = false;
	sys.time = 0.0;
	sys.cycle = 0;
	sys.emitCarry = 0.0;
	sys.distanceCarry = 0.0;
	sys.world = world;
	sys.placed = true;
	sys.stepFrom = world.position();
	sys.stepTo = world.position();
	const delayDraw: float32 = unitDraw(sys.systemSeed, DRAW_START_DELAY);
	sys.delayLeft = sys.curves.startDelay.evaluate(0.0, delayDraw) as float64;
	const asset: Borrow<ParticleSystemAsset> = sys.asset;
	if (recordsTrails(asset) && sys.simTarget != SimTarget.Gpu) {
		const c: Borrow<CompiledCurves> = sys.curves;
		sys.trails = TrailRings.create(sys.capacity, ringPoints(asset, c, trailStep(sys)));
	}
}

// ParticleSystem.Stop: emission ends; `clear` also removes the live particles.
export function stopSystem(ref sys: ParticleSystem, clear: boolean): void {
	if (clear && sys.simTarget == SimTarget.Gpu && sys.gpuSim >= 0) {
		closeGpuTarget(sys);
		openGpuTarget(sys);
	}
	stopOnCpu(sys, clear);
}

// stopSystem of a system the CPU runs.
export function stopOnCpu(ref sys: ParticleSystem, clear: boolean): void {
	sys.emitting = false;
	if (clear) {
		sys.count = 0;
		sys.trails.orphans.length = 0;
	}
}

// The mesh ShapeType.Mesh spawns on, in the emitter's space, by the asset's meshShapeType; give it before
// playSystem, and again whenever it moves, as a skinned mesh does each frame.
export function placeSpawnMesh(
	ref sys: ParticleSystem, positions: Readonly<Span<Vec3>>, normals: Readonly<Span<Vec3>>, indices: Readonly<Span<int32>>,
): Result<int32, SpawnMeshError> {
	const patches: Vec<Vec4f> = try spawnPatches(sys.asset.shape.meshShapeType, positions, normals, indices);
	sys.patches = patches;
	sys.patchesAt = sys.patchesAt + 1;
	return Result.ok((sys.patches.length as int32) / PATCH_ROWS);
}

function lacksMesh(sys: ParticleSystem): boolean {
	return sys.asset.shape.enabled && sys.asset.shape.shapeType == ShapeType.Mesh && sys.patches.length == 0;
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
function enterStep(ref sys: ParticleSystem, frame: FrameSteps, k: int32): float64 {
	const start: float64 = (k as float64) * frame.h - frame.before;
	sys.stepFrom = sys.frameFrom.lerp(sys.frameTo, frameFraction(start, frame.dt));
	sys.stepTo = sys.frameFrom.lerp(sys.frameTo, frameFraction(start + frame.h, frame.dt));
	return frame.h * (sys.asset.main.simulationSpeed as float64);
}

// Runs the frame's step `k` of a system the CPU runs, but for its app modules; answers its seconds. An
// effect runs those itself: msc cannot prove a call through a function value leaves the array that
// holds its systems in place.
export function stepWithin(ref sys: ParticleSystem, frame: FrameSteps, k: int32): float32 {
	const h: float64 = enterStep(sys, frame, k);
	stepBy(sys, h);
	return h as float32;
}

// Advance by one frame of `frameTime` seconds with the emitter at `world`. Runs whole fixed steps
// and keeps the rest for the next update; the emitter moves linearly across the frame's steps.
// A system inside an effect is advanced by the effect instead.
export function updateSystem(
	ref sys: ParticleSystem,
	frameTime: float64,
	world: Mat4,
): Result<int32, ParticleSystemError> {
	if (!Number.isFinite(frameTime) || frameTime < 0.0) {
		return Result.err(ParticleSystemError.NonFiniteStep);
	}
	const placed: Borrow<ParticleSystemAsset> = sys.asset;
	if (!volumesPlaced(placed, sys.vectorField, sys.distanceField) || lacksMesh(sys)) {
		return Result.err(ParticleSystemError.MissingVolume);
	}
	const frame: FrameSteps = frameSteps(sys.clock, frameTime);
	beginFrame(sys, world, frame);
	for (let k = 0; k < frame.count; k++) {
		if (sys.simTarget != SimTarget.Gpu) {
			runModules(sys, stepWithin(sys, frame, k));
			continue;
		}
		const h: float64 = enterStep(sys, frame, k);
		advanceEmitter(sys, h);
		stepGpuTarget(sys, h as float32);
	}
	return Result.ok(sys.count);
}

function frameFraction(at: float64, dt: float64): float32 {
	if (!(dt > 0.0)) { return 1.0; }
	return saturate((at / dt) as float32);
}

// The emitter matrix `age` seconds before the end of the current step: the step's end moved back
// by the emitter velocity, which Inherit Velocity also reads, so a Custom velocity shifts a spawn
// of a static emitter too (tests/unity/goldens/tie_world_*).
function emitterAt(sys: ParticleSystem, age: float32): Mat4 {
	const p: Vec3 = sys.stepTo - sys.emitterVelocity.scaled(age);
	return { ...sys.world, m41: p.x, m42: p.y, m43: p.z };
}

// ---- one step (SIM §6.3) ----

export function stepBy(ref sys: ParticleSystem, h64: float64): void {
	const h: float32 = h64 as float32;
	advanceEmitter(sys, h64);
	sys.trails.drainOrphans(h);
	updateParticles(sys, h);
	if (!sys.emitting && sys.count == 0 && sys.playing) {
		sys.playing = false;
		sys.finished = true;
	}
}

// The runs the step's emitter hands to the GPU target; T0 births them as they come.
let stepRuns: Vec<SpawnRun> = [];

// The emitter's clock for one step, the same on both targets: its timers, then the spawns due.
function advanceEmitter(ref sys: ParticleSystem, h64: float64): void {
	stepRuns.length = 0;
	sys.stepIndex = sys.stepIndex + 1;
	sys.arcPhase = sys.arcPhase
		+ (sys.curves.arcSpeed.evaluate(normalizedTime(sys), 0.0) as float64) * h64;
	sys.radiusPhase = sys.radiusPhase
		+ (sys.curves.radiusSpeed.evaluate(normalizedTime(sys), 0.0) as float64) * h64;
	if (sys.asset.noise.enabled) {
		sys.noiseScroll = sys.noiseScroll + (sys.curves.noiseScroll.evaluate(normalizedTime(sys), 0.0) as float64) * h64;
	}
	if (sys.playing) { advanceTime(sys, h64); }
}

function normalizedTime(sys: ParticleSystem): float32 {
	return saturate((sys.time / (sys.asset.main.duration as float64)) as float32);
}

// Start delay, then the cycle clock, kept in float32 as Unity's is: `sys.time` holds a float32
// value, each step adds the step as float32, and a step that reaches the end of a looping cycle
// wraps by subtracting the duration (tests/unity/goldens/tie_*).
function advanceTime(ref sys: ParticleSystem, h: float64): void {
	let dt: float64 = h;
	if (sys.delayLeft > 0.0) {
		sys.delayLeft = sys.delayLeft - dt;
		if (sys.delayLeft > 0.0) { return; }
		dt = -sys.delayLeft;
		sys.delayLeft = 0.0;
	}
	if (!sys.emitting) { return; }
	const duration: float32 = sys.asset.main.duration;
	const t0: float32 = sys.time as float32;
	const t1: float32 = t0 + (dt as float32);
	const wraps: boolean = !(t1 < duration);
	emitStep(sys, t0, t1, h);
	if (!wraps) {
		sys.time = t1 as float64;
		return;
	}
	if (!sys.asset.main.loop) {
		sys.time = duration as float64;
		sys.emitting = false;
		return;
	}
	sys.cycle = sys.cycle + 1;
	let rest: float32 = t1 - duration;
	while (rest >= duration) {
		rest = rest - duration;
		sys.cycle = sys.cycle + 1;
	}
	emitBursts(sys, 0.0, rest, 0.0, h as float32);
	sys.time = rest as float64;
}

// Where, in count units past the carry, the `ahead`-th next rate spawn falls under phase jitter.
function jitteredDue(sys: ParticleSystem, jitter: float32, ahead: int32): float32 {
	return 1.0 + jitter * unitDraw(mix(sys.systemSeed, sys.rateIndex + (ahead as uint32)), DRAW_PHASE);
}

// Births a run's particles, oldest first, or hands the run to the GPU target.
function emitRun(ref sys: ParticleSystem, run: SpawnRun): void {
	if (sys.simTarget == SimTarget.Gpu) {
		stepRuns.push(run);
		return;
	}
	const count: int32 = run.cycle.x as int32;
	if (count < 1) { return; }
	const shape: ShapeRows = shapeOf(sys);
	for (let k = 0; k < count; k++) {
		const born = runInstant(run, k as float32);
		spawnParticle(sys, shape, born.age, born.cycleN, {
			index: (run.place.x as int32) + k, count: run.place.y as int32, arcTimer: 0.0, radiusTimer: 0.0,
		});
	}
}

// Emission over one step from cycle time `t0` to `t1`, which may pass the end of the cycle.
// Rate spawns carry the fractional count in float32 over the step's own length, so a spawn that
// falls exactly on a step end lands in the next step, as Unity's does (tests/unity/goldens/tie_emission_*),
// and are placed at their own instants; bursts are placed by emitBursts.
function emitStep(ref sys: ParticleSystem, t0: float32, t1: float32, h: float64): void {
	const emission = sys.asset.emission;
	if (!emission.enabled) { return; }
	const duration: float32 = sys.asset.main.duration;
	const wraps: boolean = !(t1 < duration);
	const last: boolean = wraps && !sys.asset.main.loop;
	const end: float32 = wraps ? duration : t1;
	const after: float32 = wraps ? t1 - duration : 0.0;
	const span: float32 = last ? duration - t0 : t1 - t0;
	const lastAfter: float32 = last ? after : 0.0;
	const cycleN: float32 = saturate(t0 / duration);
	const rateDraw: float32 = unitDraw(mix(sys.systemSeed, sys.stepIndex), DRAW_RATE);
	const rate: float32 = sys.curves.rateOverTime.evaluate(cycleN, rateDraw);
	const jitter: float32 = emission.phaseRandomness;
	if (rate > 0.0 && span > 0.0 && jitter == 0.0) {
		sys.emitCarry = sys.emitCarry + rate * span;
		const n: int32 = Math.floor(sys.emitCarry as float64) as int32;
		sys.emitCarry = sys.emitCarry - (n as float32);
		emitRun(sys, {
			due: vec4f(sys.emitCarry, rate, span, lastAfter), cycle: vec4f(n as float32, t1 - lastAfter, duration, -1.0),
			place: vec4f(0.0, n as float32, 0.0, 0.0),
		});
	} else if (rate > 0.0 && span > 0.0) {
		// Spawn j is due at count (j + 1) + jitter * u_j: later by up to `jitter` of the spacing,
		// in order because jitter <= 1; the step counts its spawns first, for BurstSpread.
		const carried: float32 = sys.emitCarry + rate * span;
		let n: int32 = 0;
		while (carried >= (n as float32) + jitteredDue(sys, jitter, n)) { n = n + 1; }
		for (let j = 0; j < n; j++) {
			emitRun(sys, {
				due: vec4f((carried - (j as float32) - jitteredDue(sys, jitter, j)) / rate, 0.0, span, lastAfter),
				cycle: vec4f(1.0, t1 - lastAfter, duration, -1.0), place: vec4f(j as float32, n as float32, 0.0, 0.0),
			});
		}
		sys.rateIndex = sys.rateIndex + (n as uint32);
		sys.emitCarry = carried - (n as float32);
	}
	const distanceRate: float32 = sys.curves.rateOverDistance.evaluate(cycleN, rateDraw);
	if (distanceRate > 0.0 && end > t0) {
		const spanD: float32 = end - t0;
		const moved: float32 = (sys.stepTo - sys.stepFrom).length();
		const share: float64 = h > 0.0 ? (spanD as float64) / h : 1.0;
		sys.distanceCarry = sys.distanceCarry + ((distanceRate * moved) as float64) * share;
		const n: int32 = Math.floor(sys.distanceCarry) as int32;
		sys.distanceCarry = sys.distanceCarry - (n as float64);
		if (n > 0) {
			// Evenly over the span, each in the middle of its share.
			emitRun(sys, {
				due: vec4f(0.5, (n as float32) / spanD, spanD, after), cycle: vec4f(n as float32, 0.0, duration, cycleN),
				place: vec4f(0.0, n as float32, 0.0, 0.0),
			});
		}
	}
	emitBursts(sys, t0, end, after, h as float32);
}

function emitBursts(ref sys: ParticleSystem, a: float32, b: float32, after: float32, h: float32): void {
	if (!sys.asset.emission.enabled || !(b > a)) { return; }
	for (let i = 0; i < (sys.asset.emission.bursts.length as int32); i++) {
		emitBurst(sys, i, a, b, after, h);
	}
}

// The bursts due in the cycle span [a, b), which ends `after` seconds before the step does. The
// first occurrence of a burst is placed at its own time; a repeat, or any occurrence in a later
// cycle, is placed at the start of the step that holds it (tests/unity/goldens/tie_burst_*, burst_cycles,
// burst_loop_t0).
function emitBurst(ref sys: ParticleSystem, index: int32, a: float32, b: float32, after: float32, h: float32): void {
	const burst: Burst = sys.asset.emission.bursts[index];
	const duration: float32 = sys.asset.main.duration;
	const interval: float32 = burst.repeatInterval;
	let j: int32 = 0;
	if (burst.cycleCount != 1 && a > burst.time) {
		j = Math.ceil(((a - burst.time) / interval) as float64) as int32;
	}
	while (burst.cycleCount == 0 || j < burst.cycleCount) {
		const at: float32 = burst.time + (burst.cycleCount == 1 ? 0.0 : (j as float32) * interval);
		if (!(at < b)) { return; }
		if (at >= a) {
			const key: uint32 = mix(mix(mix(sys.systemSeed, index as uint32), sys.cycle as uint32), j as uint32);
			if (unitDraw(key, DRAW_BURST) < burst.probability) {
				const atN: float32 = saturate(at / duration);
				const countValue: float32 =
					sys.curves.burstCounts[index].evaluate(atN, unitDraw(key, DRAW_BURST_COUNT));
				const n: int32 = Math.round(countValue) as int32;
				const first: boolean = sys.cycle == 0 && j == 0;
				const age: float32 = first ? (b - at) + after : h;
				if (n > 0) {
					emitRun(sys, {
						due: vec4f(age, 0.0, age, 0.0), cycle: vec4f(n as float32, 0.0, duration, atN),
						place: vec4f(0.0, n as float32, 0.0, 0.0),
					});
				}
			}
		}
		if (burst.cycleCount == 1) { return; }
		j = j + 1;
	}
}

// ---- spawn (SIM §6.3 step 4) ----

function put(ref sys: ParticleSystem, c: int32, i: int32, value: float32): void {
	sys.data[c * sys.stride + i] = value;
}

function get(sys: ParticleSystem, c: int32, i: int32): float32 {
	return sys.data[c * sys.stride + i];
}

// The slot a new particle takes: the next free one, or with a ring buffer the oldest; -1 drops it.
function claimSlot(ref sys: ParticleSystem): int32 {
	if (sys.count < sys.capacity) {
		sys.count = sys.count + 1;
		return sys.count - 1;
	}
	if (sys.asset.main.ringBufferMode == RingBufferMode.Disabled) { return -1; }
	const slot: int32 = sys.ringIndex;
	sys.ringIndex = (sys.ringIndex + 1) % sys.capacity;
	return slot;
}

// A particle born `age` seconds before the end of the step, at normalized cycle time `cycleN`.
function spawnParticle(ref sys: ParticleSystem, shape: ShapeRows, age: float32, cycleN: float32, slot: ShapeSlot): void {
	sys.spawned = sys.spawned + 1;
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const origin: Mat4 = local ? identity() : emitterAt(sys, age);
	const _slot = spawnAt(sys, shape, origin, sys.emitterVelocity, mix(sys.systemSeed, sys.spawned), age, cycleN, slot);
}

function shapeOf(sys: ParticleSystem): ShapeRows {
	return shapeRows(sys.asset.shape, (sys.patches.length as int32) / PATCH_ROWS);
}

// A spawn on the mesh or the distance field the app placed (surfaceBlock.ms).
function spotOnPlaced(sys: ParticleSystem, shape: ShapeRows, seed: uint32): ShapeSpot {
	if (shape.kind.x == SHAPE_MESH) {
		if (sys.patches.length == 0) { unreachable("ShapeType.Mesh spawns on the mesh placeSpawnMesh gives, and the app gave none"); }
		let at: int32 = patchDrawn(seed, shape.kind.w) * PATCH_ROWS;
		if (!patchKept(seed, sys.patches[at].w)) { at = (sys.patches[at + 1].w as int32) * PATCH_ROWS; }
		const patch: Patch = {
			corner: sys.patches[at], across: sys.patches[at + 1], along: sys.patches[at + 2],
			normal: sys.patches[at + 3], normalAcross: sys.patches[at + 4], normalAlong: sys.patches[at + 5],
		};
		return placedSpot(shape, seed, patchSpot(patch, seed, shape.kind.y));
	}
	const f: SdfRows = sdfRows(true, sys.distanceField);
	let spot: FieldSpot = { at: fieldStart(seed, f), out: vec3f(0.0, 0.0, 0.0) };
	for (let k = 0; k < FIELD_STEPS; k++) {
		spot = fieldStep(spot.at, sdfTexels(spot.at, sys.distanceField.texture, f), f, shape.kind.z);
	}
	return placedSpot(shape, seed, { position: spot.at, direction: spot.out });
}

// A particle from the shape placed by `origin`, which carries simulation space; `emitterVelocity`
// feeds Inherit Velocity. Returns its slot, or -1 when the system is full.
function spawnAt(
	ref sys: ParticleSystem, shape: ShapeRows, origin: Mat4, emitterVelocity: Vec3, seed: uint32, age: float32,
	cycleN: float32, slot: ShapeSlot,
): int32 {
	const i: int32 = claimSlot(sys);
	if (i < 0) { return -1; }
	// PENDING3D: particle-random-per-life
	sys.seeds[i] = seed;
	sys.inside[i] = 0;
	const m: Borrow<MainModule> = sys.asset.main;
	const c: Borrow<CompiledCurves> = sys.curves;
	const world: Mat4 = inSimulation(shape) ? identity() : origin;
	const timers: ShapeSlot = {
		...slot,
		arcTimer: (sys.arcPhase as float32) - c.arcSpeed.evaluate(cycleN, 0.0) * age,
		radiusTimer: (sys.radiusPhase as float32) - c.radiusSpeed.evaluate(cycleN, 0.0) * age,
	};
	const sample: ShapeSample = onPlaced(sys.asset.shape) ? sampleOf(spotOnPlaced(sys, shape, seed)) : sampleShape(shape, seed, timers);
	let lifetime: float32 = c.startLifetime.evaluate(cycleN, unitDraw(seed, DRAW_LIFETIME));
	if (sys.asset.lifetimeByEmitterSpeed.enabled) {
		const u: float32 = within(sys.asset.lifetimeByEmitterSpeed.range, sys.emitterVelocity.length());
		lifetime = lifetime * c.lifetimeByEmitterSpeed.evaluate(u, unitDraw(seed, DRAW_LIFETIME_SPEED));
	}
	const speed: float32 = c.startSpeed.evaluate(cycleN, unitDraw(seed, DRAW_SPEED));
	let pos: Vec3 = sample.position;
	const direction: Vec3 = sys.asset.spread.enabled
		? spreadDirection(sys.asset.spread, seed, sys.asset.space2D) : sample.direction;
	let vel: Vec3 = direction.scaled(speed);
	pos = pos * world;
	vel = vel.transformDirection(world);
	if (sys.asset.inheritVelocity.enabled && sys.asset.inheritVelocity.mode == InheritVelocityMode.Initial
		&& m.simulationSpace == SimulationSpace.World) {
		const k: float32 = c.inheritVelocity.evaluate(cycleN, unitDraw(seed, DRAW_INHERIT));
		vel = vel + emitterVelocity.scaled(k);
	}
	if (sys.asset.space2D) {
		pos = vec3(pos.x, pos.y, 0.0);
		vel = vec3(vel.x, vel.y, 0.0);
	}
	// Unity floors a start size at 0 (measured on x by m3d_negsize_x, assumed for y and z).
	const sx: float32 = Math.max(0.0, c.startSizeX.evaluate(cycleN, unitDraw(seed, DRAW_SIZE)));
	const sy: float32 = m.startSize3D ?
		Math.max(0.0, c.startSizeY.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Y))) : sx;
	const sz: float32 = m.startSize3D ?
		Math.max(0.0, c.startSizeZ.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Z))) : sx;
	const flip: float32 = rotationSign(seed, m.flipRotation);
	const rz: float32 = c.startRotationZ.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Z)) * flip;
	const rx: float32 = m.startRotation3D ? c.startRotationX.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION)) * flip : 0.0;
	const ry: float32 = m.startRotation3D ? c.startRotationY.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Y)) * flip : 0.0;
	const color: ParticleColor = m.startColor.evaluate(cycleN, unitDraw(seed, DRAW_COLOR));
	put(sys, POS_X, i, pos.x);
	put(sys, POS_Y, i, pos.y);
	put(sys, POS_Z, i, pos.z);
	put(sys, VEL_X, i, vel.x);
	put(sys, VEL_Y, i, vel.y);
	put(sys, VEL_Z, i, vel.z);
	put(sys, MOVE_X, i, vel.x);
	put(sys, MOVE_Y, i, vel.y);
	put(sys, MOVE_Z, i, vel.z);
	put(sys, AGE, i, 0.0);
	put(sys, PENDING, i, age);
	put(sys, LIFETIME, i, lifetime);
	put(sys, START_SIZE_X, i, sx);
	put(sys, START_SIZE_Y, i, sy);
	put(sys, START_SIZE_Z, i, sz);
	put(sys, ROT_X, i, rx);
	put(sys, ROT_Y, i, ry);
	put(sys, ROT_Z, i, rz);
	put(sys, START_R, i, color.r);
	put(sys, START_G, i, color.g);
	put(sys, START_B, i, color.b);
	put(sys, START_A, i, color.a);
	startAppearance(sys, i);
	put(sys, BIRTH_CARRY, i, 0.0);
	put(sys, BIRTH_CARRY + 1, i, 0.0);
	const ribbons: uint32 = sys.asset.trails.ribbonCount > 1 ? sys.asset.trails.ribbonCount as uint32 : 1;
	put(sys, RIBBON, i, (sys.spawned % ribbons) as float32);
	if (sys.trails.perSlot > 0) { sys.trails.clearSlot(i); }
	return i;
}

// A newborn shows its start colour and size until its first update, so a Birth event and the
// collision radius of its first step read real values.
function startAppearance(ref sys: ParticleSystem, i: int32): void {
	for (let k = 0; k < 3; k++) { put(sys, SIZE_X + k, i, get(sys, START_SIZE_X + k, i)); }
	for (let k = 0; k < 4; k++) { put(sys, COLOR_R + k, i, get(sys, START_R + k, i)); }
}

// Spawns a sub-emitter's children for one event of its parent, with the parent's properties the
// entry inherits: colour and size multiply, rotation adds, lifetime shrinks with the parent's age.
export function spawnFromEvent(
	ref sys: ParticleSystem, event: ParticleEvent, properties: BitSet<SubEmitterProperty>, key: uint32,
): void {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	let n: int32 = event.count;
	if (n < 0) {
		n = 0;
		for (let b = 0; b < (sys.asset.emission.bursts.length as int32); b++) {
			const value: float32 = sys.curves.burstCounts[b].evaluate(0.0, unitDraw(mix(key, b as uint32), DRAW_BURST_COUNT));
			n = n + (Math.round(value) as int32);
		}
	}
	const shape: ShapeRows = shapeOf(sys);
	for (let k = 0; k < n; k++) {
		// Rate children spread along the parent's path over the step, oldest first.
		const along: float32 = event.count < 0 ? 1.0 : ((k + 1) as float32) / (n as float32);
		const p: Vec3 = event.from.lerp(event.position, along);
		const age: float32 = event.count < 0 ? event.before : event.before * (1.0 - along);
		const origin: Mat4 = local ? translation(p.x, p.y, p.z) : { ...sys.world, m41: p.x, m42: p.y, m43: p.z };
		sys.spawned = sys.spawned + 1;
		const i: int32 = spawnAt(sys, shape, origin, event.velocity, mix(key, k as uint32), age, 0.0,
			{ index: k, count: n, arcTimer: 0.0, radiusTimer: 0.0 });
		if (i < 0) { return; }
		if (properties.has(SubEmitterProperty.InheritColor)) {
			put(sys, START_R, i, get(sys, START_R, i) * event.color.r);
			put(sys, START_G, i, get(sys, START_G, i) * event.color.g);
			put(sys, START_B, i, get(sys, START_B, i) * event.color.b);
			put(sys, START_A, i, get(sys, START_A, i) * event.color.a);
		}
		if (properties.has(SubEmitterProperty.InheritSize)) {
			put(sys, START_SIZE_X, i, get(sys, START_SIZE_X, i) * event.size.x);
			put(sys, START_SIZE_Y, i, get(sys, START_SIZE_Y, i) * event.size.y);
			put(sys, START_SIZE_Z, i, get(sys, START_SIZE_Z, i) * event.size.z);
		}
		startAppearance(sys, i);
		if (properties.has(SubEmitterProperty.InheritRotation)) {
			put(sys, ROT_X, i, get(sys, ROT_X, i) + event.rotation.x);
			put(sys, ROT_Y, i, get(sys, ROT_Y, i) + event.rotation.y);
			put(sys, ROT_Z, i, get(sys, ROT_Z, i) + event.rotation.z);
		}
		if (properties.has(SubEmitterProperty.InheritLifetime)) {
			put(sys, LIFETIME, i, get(sys, LIFETIME, i) * (1.0 - event.ageFraction));
		}
	}
}

// The event a particle makes, carrying the state its children may inherit.
export function eventOf(
	sys: ParticleSystem, i: int32, kind: SubEmitterType, position: Vec3, velocity: Vec3, before: float32,
	ageFraction: float32,
): ParticleEvent {
	return {
		kind: kind, trigger: TriggerEvent.Inside, link: -1, count: -1,
		position: position, from: position, velocity: velocity, normal: vec3(0.0, 1.0, 0.0), collider: -1,
		color: { r: get(sys, COLOR_R, i), g: get(sys, COLOR_G, i), b: get(sys, COLOR_B, i), a: get(sys, COLOR_A, i) },
		size: vec3(get(sys, SIZE_X, i), get(sys, SIZE_Y, i), get(sys, SIZE_Z, i)),
		rotation: vec3(get(sys, ROT_X, i), get(sys, ROT_Y, i), get(sys, ROT_Z, i)),
		ageFraction: ageFraction, before: before, seed: sys.seeds[i],
	};
}

// ---- update of the live particles (SIM §6.3 steps 5-14) ----

// The matrices that carry a direction between the module's space and the simulation's.
struct Spaces {
	toWorld: Mat4;
	toLocal: Mat4;
	local: boolean;
}

function intoSimulation(spaces: Spaces, moduleSpace: SimulationSpace, v: Vec3): Vec3 {
	if (spaces.local && moduleSpace == SimulationSpace.World) { return v.transformDirection(spaces.toLocal); }
	if (!spaces.local && moduleSpace == SimulationSpace.Local) { return v.transformDirection(spaces.toWorld); }
	return v;
}

function forBlock(v: Vec3): Vec3f { return vec3f(v.x, v.y, v.z); }
function ofBlock(v: Vec3f): Vec3 { return vec3(v.x, v.y, v.z); }

function outOfSimulation(spaces: Spaces, moduleSpace: SimulationSpace, v: Vec3): Vec3 {
	if (spaces.local && moduleSpace == SimulationSpace.World) { return v.transformDirection(spaces.toWorld); }
	if (!spaces.local && moduleSpace == SimulationSpace.Local) { return v.transformDirection(spaces.toLocal); }
	return v;
}

// What the Noise module gives a batch where its field reads (x, y, z), remapped by its curves when they
// are on: the velocity in place of the field, the spin and the factor of the size.
function noisePushes(
	ref sys: ParticleSystem, seeds: uint32[BATCH], tNs: float32[BATCH], m: int32,
	ref x: float32[BATCH], ref y: float32[BATCH], ref z: float32[BATCH], ref spins: float32[BATCH], ref swells: float32[BATCH],
): void {
	const n: Borrow<NoiseModule> = sys.asset.noise;
	const c: Borrow<CompiledCurves> = sys.curves;
	let rs: float32[BATCH] = [0.0]; let at: float32[BATCH] = [0.0]; let places: float32[BATCH] = [0.0];
	let sx: float32[BATCH] = [0.0]; let sy: float32[BATCH] = [0.0]; let sz: float32[BATCH] = [0.0];
	for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], DRAW_NOISE); }
	if (n.remapEnabled) {
		for (let k = 0; k < m; k++) { at[k] = (x[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapX, at, rs, m, x);
		for (let k = 0; k < m; k++) { at[k] = (y[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapY, at, rs, m, y);
		for (let k = 0; k < m; k++) { at[k] = (z[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapZ, at, rs, m, z);
	}
	evaluateBatch(c.noiseStrengthX, tNs, rs, m, sx);
	evaluateBatch(n.separateAxes ? c.noiseStrengthY : c.noiseStrengthX, tNs, rs, m, sy);
	evaluateBatch(n.separateAxes ? c.noiseStrengthZ : c.noiseStrengthX, tNs, rs, m, sz);
	evaluateBatch(c.noisePosition, tNs, rs, m, places);
	evaluateBatch(c.noiseRotation, tNs, rs, m, spins);
	evaluateBatch(c.noiseSize, tNs, rs, m, swells);
	// Damping keeps the displacement of the field the same at any frequency (measured 2x the undamped
	// amplitude at frequency 0.5, tests/unity/goldens/noise_*).
	const damp: float32 = n.damping ? 1.0 / n.frequency : 1.0;
	for (let k = 0; k < m; k++) {
		const push: NoisePush = noisePush(vec3f(x[k], y[k], z[k]), vec3f(sx[k], sy[k], sz[k]), places[k] * damp, spins[k], swells[k]);
		x[k] = push.velocity.x;
		y[k] = push.velocity.y;
		z[k] = push.velocity.z;
		spins[k] = push.spin;
		swells[k] = push.size;
	}
}

// Godot's linear, radial and tangential accelerations of a particle `diff` from the emitter's origin,
// read from the velocity before this step's gravity (cpp:965-985).
function accelerationAt(sys: ParticleSystem, seed: uint32, tN: float32, vel: Vec3, diff: Vec3, gravity: Vec3): Vec3 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const values: Vec3f = vec3f(
		c.linearAcceleration.evaluate(tN, unitDraw(seed, DRAW_LINEAR_ACCELERATION)),
		c.radialAcceleration.evaluate(tN, unitDraw(seed, DRAW_RADIAL_ACCELERATION)),
		c.tangentialAcceleration.evaluate(tN, unitDraw(seed, DRAW_TANGENTIAL_ACCELERATION)),
	);
	return ofBlock(accelerations(forBlock(vel), forBlock(diff), forBlock(gravity), values, sys.asset.space2D));
}

// Godot's turbulence mix: `v` turned toward the unit `toward` by `k`, its speed kept and raised by
// up to a fifth as `k` falls (cpp:1050-1052).
function steered(v: Vec3, toward: Vec3, k: float32): Vec3 {
	const speed: float32 = v.length() * (1.0 + (1.0 - k) * 0.2);
	return v.scaled(1.0 - k) + toward.scaled(speed * k);
}

function requireVolumes(asset: ParticleSystemAsset, vectorField: ParticleVolume, distanceField: ParticleVolume): void {
	if (volumesPlaced(asset, vectorField, distanceField)) { return; }
	unreachable("a particle module reads vectorField or distanceField, and the app placed no texture there");
}

// What the motion of a step leaves for the passes after it, a column each: the velocity set anew each
// step, the speed modifier, the noise's spin and size, and the age fraction the step began its modules at.
const KEPT_X: int32 = 0;
const KEPT_Y: int32 = 1;
const KEPT_Z: int32 = 2;
const KEPT_SCALE: int32 = 3;
const KEPT_SPIN: int32 = 4;
const KEPT_SIZE: int32 = 5;
const KEPT_LIFE: int32 = 6;
const KEPT_COLUMNS: int32 = 7;

function batchSize(live: int32, at: int32): int32 { return live - at < BATCH ? live - at : BATCH; }

function varies(c: CompiledMinMaxCurve): boolean {
	return c.mode == CurveMode.TwoConstants || c.mode == CurveMode.TwoCurves;
}

// A step takes the dead out by looking over this many ages at once.
const DEATH_SCAN: int32 = 16;

// Ages every particle by the step, a newborn by the part of it since its birth, and frees the slots of
// the dead, unless visitParticles must: their events are wanted, or a trigger kills in the same pass.
// Returns the live count. As in Unity, the last particle takes a dead one's slot.
function ageParticles(ref sys: ParticleSystem, h: float32): int32 {
	const stride: int32 = sys.stride;
	let live: int32 = sys.count;
	let pending: float32[BATCH] = [0.0];
	for (let at = 0; at < live; at += BATCH) {
		const m: int32 = batchSize(live, at);
		{
			const from = sys.data[PENDING * stride + at..PENDING * stride + at + m];
			for (let k = 0; k < m; k++) { pending[k] = from[k]; }
		}
		let age = sys.data[AGE * stride + at..AGE * stride + at + m];
		for (let k = 0; k < m; k++) { age[k] = age[k] + (pending[k] >= 0.0 ? pending[k] : h); }
	}
	const ring: RingBufferMode = sys.asset.main.ringBufferMode;
	if (ring != RingBufferMode.Disabled) {
		for (let i = 0; i < live; i++) { put(sys, AGE, i, ringAge(sys, get(sys, AGE, i), get(sys, LIFETIME, i))); }
	}
	if (sys.wantDeath || sys.asset.trigger.enabled) { return live; }
	let i: int32 = 0;
	while (i < live) {
		if (i % DEATH_SCAN == 0 && live - i >= DEATH_SCAN) {
			const ages = sys.data[AGE * stride + i..AGE * stride + i + DEATH_SCAN];
			const lives = sys.data[LIFETIME * stride + i..LIFETIME * stride + i + DEATH_SCAN];
			let dead: int32 = 0;
			for (let k = 0; k < DEATH_SCAN; k++) { dead = dead | (ages[k] > lives[k] ? 1 : 0); }
			if (dead == 0) { i = i + DEATH_SCAN; continue; }
		}
		const age: float32 = get(sys, AGE, i);
		if (!(age > get(sys, LIFETIME, i))) { i = i + 1; continue; }
		endTrail(sys, i, age);
		live = live - 1;
		moveSlot(sys, live, i);
	}
	return live;
}

// Where a ring buffer holds the age of a particle past its end.
function ringAge(sys: ParticleSystem, age: float32, lifetime: float32): float32 {
	const main: Borrow<MainModule> = sys.asset.main;
	if (main.ringBufferMode == RingBufferMode.PauseUntilReplaced) { return age >= lifetime ? lifetime * 0.99999 : age; }
	if (!(age >= lifetime * main.ringBufferLoopRange.max)) { return age; }
	const lo: float32 = lifetime * main.ringBufferLoopRange.min;
	const span: float32 = lifetime * main.ringBufferLoopRange.max - lo;
	return span > 0.0 ? lo + fract((age - lo) / span) * span : lo;
}

function updateParticles(ref sys: ParticleSystem, h: float32): void {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const spaces: Spaces = { toWorld: sys.world, toLocal: sys.world.inverseAffine(), local: local };
	const emitterN: float32 = normalizedTime(sys);
	const gravityWorld: Vec3 = sys.gravity;
	const gravity: Vec3 = local ? gravityWorld.transformDirection(spaces.toLocal) : gravityWorld;
	const origin: Vec3 = local ? vec3(0.0, 0.0, 0.0) : sys.world.position();
	const stride: int32 = sys.stride;
	const flows: boolean = sys.asset.velocityOverLifetime.enabled;
	const limits: boolean = sys.asset.limitVelocityOverLifetime.enabled;
	const noises: boolean = sys.asset.noise.enabled;
	const forced: boolean = sys.asset.forceOverLifetime.enabled;
	const accelerates: boolean = sys.asset.accelerations.enabled;
	const steers: boolean = sys.asset.turbulence.enabled;
	const collides: boolean = sys.asset.collision.enabled;
	const triggered: boolean = sys.asset.trigger.enabled;
	const turbulence: NoiseRead = {
		directions: true, strength: sys.asset.turbulence.noiseStrength, scale: shaderNoiseScale(sys.asset.turbulence.noiseScale),
		octaves: vec4f(0.0, 0.0, 0.0, 0.0), quality: 0.0,
		drift: turbulenceDrift(sys.turbulenceTime, sys.asset.turbulence.noiseSpeed, sys.asset.turbulence.noiseSpeedRandom),
	};
	const field: NoiseRead = {
		directions: false, strength: 0.0, scale: 0.0,
		octaves: vec4f(
			sys.asset.noise.frequency, sys.asset.noise.octaveCount as float32, sys.asset.noise.octaveMultiplier, sys.asset.noise.octaveScale,
		),
		quality: (sys.asset.noise.quality as int32) as float32, drift: noiseDrift(sys.noiseOffset as float64, 0.0, 0.0, sys.noiseScroll),
	};
	const inheritCurrent: boolean = sys.asset.inheritVelocity.enabled && !local
		&& sys.asset.inheritVelocity.mode == InheritVelocityMode.Current;
	const triggerAll: uint32 = triggered ? allBits(sys.asset.trigger.colliders.length as int32) : 0;
	const triggers: Vec<Vec4f> = triggered ? colliderRows(sys.asset.trigger.colliders) : [];
	const noColliders: Vec<ParticleCollider> = [];
	const surfaces: Vec<Vec4f> = !collides ? [] : surfaceRows(
		sys.asset.collision.planes, sys.asset.collision.collisionType == CollisionType.World ? sys.colliders : noColliders,
		sys.asset.collision.collidesWith,
	);
	const response: Vec4f = vec4f(
		sys.asset.collision.minKillSpeed, sys.asset.collision.maxKillSpeed, sys.asset.space2D ? 1.0 as float32 : 0.0, 0.0,
	);
	const forces: Vec<ForceFieldRows> = sys.asset.externalForces.enabled
		? forceFieldRows(sys.forceFields, sys.asset.externalForces.influenceMask) : [];
	requireVolumes(sys.asset, sys.vectorField, sys.distanceField);
	const flow: VectorFieldRows = vectorFieldRows(sys.asset.vectorField, sys.vectorField);
	const sphere: Vec4f = conformSphere(sys.asset.conformToSphere);
	const toSphere: Vec4f = spherePull(sys.asset.conformToSphere);
	const sdf: SdfRows = sdfRows(readsDistanceField(sys.asset), sys.distanceField);
	const toSdf: Vec4f = sdfPull(sys.asset.conformToSdf);
	const side: float32 = sdfSide(sys.asset.collision.sdf);
	const live0: int32 = ageParticles(sys, h);
	// Collisions, triggers, events and trails see one particle at a time, in the order removal leaves them.
	const visits: boolean = collides || triggered || sys.wantDeath || sys.births.length > 0 ||
		sys.trails.perSlot > 0 && sys.asset.modules.length == 0;
	const keeps: boolean = visits || noises;
	if (keeps && sys.kept.length == 0) { sys.kept = new Array(KEPT_COLUMNS * stride); }
	const noRanges: Vec<float32>[] = [];
	const fields: Vec<float32>[] = noises ? noiseRanges(sys.data, stride, live0, field) : noRanges;
	const directions: Vec<float32>[] = steers ? noiseRanges(sys.data, stride, live0, turbulence) : noRanges;
	const drawsGravity: boolean = varies(sys.curves.gravityModifier);
	const steady: float32 = sys.curves.gravityModifier.evaluate(emitterN, 0.0);
	const multiplies: boolean = forces.length > 0;
	let seeds: uint32[BATCH] = [0];
	let px: float32[BATCH] = [0.0]; let py: float32[BATCH] = [0.0]; let pz: float32[BATCH] = [0.0];
	let vx: float32[BATCH] = [0.0]; let vy: float32[BATCH] = [0.0]; let vz: float32[BATCH] = [0.0];
	let ax: float32[BATCH] = [0.0]; let ay: float32[BATCH] = [0.0]; let az: float32[BATCH] = [0.0];
	let dts: float32[BATCH] = [0.0]; let life: float32[BATCH] = [0.0]; let tNs: float32[BATCH] = [0.0];
	let scales: float32[BATCH] = [0.0]; let gs: float32[BATCH] = [0.0]; let sizes: float32[BATCH] = [0.0];
	let spins: float32[BATCH] = [0.0]; let swells: float32[BATCH] = [0.0];
	let tx: float32[BATCH] = [0.0]; let ty: float32[BATCH] = [0.0]; let tz: float32[BATCH] = [0.0];
	for (let at = 0; at < live0; at += BATCH) {
		const m: int32 = batchSize(live0, at);
		{ const from = sys.seeds[at..at + m]; for (let k = 0; k < m; k++) { seeds[k] = from[k]; } }
		{ const from = sys.data[POS_X * stride + at..POS_X * stride + at + m]; for (let k = 0; k < m; k++) { px[k] = from[k]; } }
		{ const from = sys.data[POS_Y * stride + at..POS_Y * stride + at + m]; for (let k = 0; k < m; k++) { py[k] = from[k]; } }
		{ const from = sys.data[POS_Z * stride + at..POS_Z * stride + at + m]; for (let k = 0; k < m; k++) { pz[k] = from[k]; } }
		{ const from = sys.data[VEL_X * stride + at..VEL_X * stride + at + m]; for (let k = 0; k < m; k++) { vx[k] = from[k]; } }
		{ const from = sys.data[VEL_Y * stride + at..VEL_Y * stride + at + m]; for (let k = 0; k < m; k++) { vy[k] = from[k]; } }
		{ const from = sys.data[VEL_Z * stride + at..VEL_Z * stride + at + m]; for (let k = 0; k < m; k++) { vz[k] = from[k]; } }
		{ const from = sys.data[LIFETIME * stride + at..LIFETIME * stride + at + m]; for (let k = 0; k < m; k++) { life[k] = from[k]; } }
		{ const from = sys.data[PENDING * stride + at..PENDING * stride + at + m]; for (let k = 0; k < m; k++) { dts[k] = from[k]; } }
		{ const from = sys.data[AGE * stride + at..AGE * stride + at + m]; for (let k = 0; k < m; k++) { tNs[k] = from[k]; } }
		{ const from = sys.data[SIZE_X * stride + at..SIZE_X * stride + at + m]; for (let k = 0; k < m; k++) { sizes[k] = from[k]; } }
		for (let k = 0; k < m; k++) {
			dts[k] = dts[k] >= 0.0 ? dts[k] : h;
			tNs[k] = saturate(tNs[k] / life[k]);
			ax[k] = 0.0;
			ay[k] = 0.0;
			az[k] = 0.0;
			scales[k] = 1.0;
			gs[k] = steady;
		}
		// Animated velocity: recomputed from zero each step, never integrated into the velocity.
		for (let k = 0; flows && k < m; k++) {
			const tN: float32 = tNs[k];
			const r: float32 = unitDraw(seeds[k], DRAW_VELOCITY);
			const linear: Vec3 = vec3(sys.curves.velocityX.evaluate(tN, r), sys.curves.velocityY.evaluate(tN, r), sys.curves.velocityZ.evaluate(tN, r));
			let animated: Vec3 = intoSimulation(spaces, sys.asset.velocityOverLifetime.space, linear);
			const centre: Vec3 = origin + vec3(
				sys.curves.orbitalOffsetX.evaluate(tN, r), sys.curves.orbitalOffsetY.evaluate(tN, r), sys.curves.orbitalOffsetZ.evaluate(tN, r),
			);
			const orbital: Vec3f = vec3f(sys.curves.orbitalX.evaluate(tN, r), sys.curves.orbitalY.evaluate(tN, r), sys.curves.orbitalZ.evaluate(tN, r));
			const pos: Vec3 = vec3(px[k], py[k], pz[k]);
			animated = animated + ofBlock(orbitVelocity(forBlock(pos - centre), orbital, sys.curves.radial.evaluate(tN, r), dts[k]));
			ax[k] = animated.x;
			ay[k] = animated.y;
			az[k] = animated.z;
			scales[k] = sys.curves.speedModifier.evaluate(tN, r);
		}
		for (let k = 0; inheritCurrent && k < m; k++) {
			const carried: Vec3 = sys.emitterVelocity.scaled(sys.curves.inheritVelocity.evaluate(tNs[k], unitDraw(seeds[k], DRAW_INHERIT)));
			ax[k] = ax[k] + carried.x;
			ay[k] = ay[k] + carried.y;
			az[k] = az[k] + carried.z;
		}
		for (let k = 0; forced && k < m; k++) {
			const r: float32 = forceDraw(seeds[k], sys.stepIndex, sys.asset.forceOverLifetime.randomized, DRAW_FORCE);
			const f: Vec3 = vec3(sys.curves.forceX.evaluate(tNs[k], r), sys.curves.forceY.evaluate(tNs[k], r), sys.curves.forceZ.evaluate(tNs[k], r));
			const pushed: Vec3 = intoSimulation(spaces, sys.asset.forceOverLifetime.space, f).scaled(dts[k]);
			vx[k] = vx[k] + pushed.x;
			vy[k] = vy[k] + pushed.y;
			vz[k] = vz[k] + pushed.z;
		}
		for (let k = 0; drawsGravity && k < m; k++) {
			gs[k] = sys.curves.gravityModifier.evaluate(emitterN, unitDraw(seeds[k], DRAW_GRAVITY));
		}
		for (let k = 0; accelerates && k < m; k++) {
			const vel: Vec3 = vec3(vx[k], vy[k], vz[k]);
			const gained: Vec3 = accelerationAt(
				sys, seeds[k], tNs[k], vel, vec3(px[k], py[k], pz[k]) - origin, gravity.scaled(gs[k]),
			).scaled(dts[k]);
			vx[k] = vx[k] + gained.x;
			vy[k] = vy[k] + gained.y;
			vz[k] = vz[k] + gained.z;
		}
		if (drawsGravity || steady != 0.0) {
			for (let k = 0; k < m; k++) {
				const g: float32 = gs[k] * dts[k];
				vx[k] = vx[k] + gravity.x * g;
				vy[k] = vy[k] + gravity.y * g;
				vz[k] = vz[k] + gravity.z * g;
			}
		}
		for (let k = 0; multiplies && k < m; k++) {
			const multiplier: float32 = sys.curves.externalMultiplier.evaluate(tNs[k], unitDraw(seeds[k], DRAW_GRAVITY));
			let through: Vec3f = vec3f(vx[k], vy[k], vz[k]);
			for (const field of forces) {
				through = throughForceField(through, vec3f(px[k], py[k], pz[k]), sizes[k], field, multiplier, dts[k]);
			}
			vx[k] = through.x;
			vy[k] = through.y;
			vz[k] = through.z;
		}
		for (let k = 0; sys.asset.vectorField.enabled && k < m; k++) {
			const inside: Vec4f = vectorFieldPoint(vec3f(px[k], py[k], pz[k]), flow);
			if (!(inside.w > 0.0)) { continue; }
			const drawn: Vec3f = throughVectorField(
				vec3f(vx[k], vy[k], vz[k]), sampleVolume(sys.vectorField.texture, inside.xyz, true).xyz, flow, dts[k],
			);
			vx[k] = drawn.x;
			vy[k] = drawn.y;
			vz[k] = drawn.z;
		}
		for (let k = 0; sys.asset.conformToSphere.enabled && k < m; k++) {
			const drawn: Vec3f = conformToSphere(vec3f(vx[k], vy[k], vz[k]), vec3f(px[k], py[k], pz[k]), sphere, toSphere, dts[k]);
			vx[k] = drawn.x;
			vy[k] = drawn.y;
			vz[k] = drawn.z;
		}
		for (let k = 0; sys.asset.conformToSdf.enabled && k < m; k++) {
			const place: Vec3f = vec3f(px[k], py[k], pz[k]);
			const drawn: Vec3f = conformToSdf(
				vec3f(vx[k], vy[k], vz[k]), place, sdfTexels(place, sys.distanceField.texture, sdf), sdf, toSdf, dts[k],
			);
			vx[k] = drawn.x;
			vy[k] = drawn.y;
			vz[k] = drawn.z;
		}
		if (noises && fields.length > 0) {
			const range: Borrow<Vec<float32>> = fields[at / NOISE_RANGE];
			const n: int32 = (range.length as int32) / 3;
			const first: int32 = at % NOISE_RANGE;
			{ const from = range[first..first + m]; for (let k = 0; k < m; k++) { tx[k] = from[k]; } }
			{ const from = range[n + first..n + first + m]; for (let k = 0; k < m; k++) { ty[k] = from[k]; } }
			{ const from = range[2 * n + first..2 * n + first + m]; for (let k = 0; k < m; k++) { tz[k] = from[k]; } }
		} else if (noises) {
			noiseBatch(field, px, py, pz, m, tx, ty, tz);
		}
		if (noises) {
			noisePushes(sys, seeds, tNs, m, tx, ty, tz, spins, swells);
			for (let k = 0; k < m; k++) {
				ax[k] = ax[k] + tx[k];
				ay[k] = ay[k] + ty[k];
				az[k] = az[k] + tz[k];
			}
		}
		for (let k = 0; limits && k < m; k++) {
			let drag: float32 = sys.curves.drag.evaluate(tNs[k], unitDraw(seeds[k], DRAW_LIMIT));
			if (sys.asset.limitVelocityOverLifetime.multiplyDragByParticleSize) { drag = dragBySize(drag, sizes[k]); }
			const slowed: Vec3f = dragged(
				vec3f(vx[k], vy[k], vz[k]), drag, sys.asset.limitVelocityOverLifetime.multiplyDragByParticleVelocity ? 1.0 : 0.0, dts[k],
			);
			vx[k] = slowed.x;
			vy[k] = slowed.y;
			vz[k] = slowed.z;
		}
		// Godot steers after its forces and damping, before the velocity limit (cpp:1039-1062).
		if (steers && directions.length > 0) {
			const range: Borrow<Vec<float32>> = directions[at / NOISE_RANGE];
			const n: int32 = (range.length as int32) / 3;
			const first: int32 = at % NOISE_RANGE;
			{ const from = range[first..first + m]; for (let k = 0; k < m; k++) { tx[k] = from[k]; } }
			{ const from = range[n + first..n + first + m]; for (let k = 0; k < m; k++) { ty[k] = from[k]; } }
			{ const from = range[2 * n + first..2 * n + first + m]; for (let k = 0; k < m; k++) { tz[k] = from[k]; } }
		} else if (steers) {
			noiseBatch(turbulence, px, py, pz, m, tx, ty, tz);
		}
		for (let k = 0; steers && k < m; k++) {
			if (!(dts[k] > 0.0)) { continue; }
			const share: float32 = saturate(sys.curves.turbulenceInfluence.evaluate(tNs[k], unitDraw(seeds[k], DRAW_TURBULENCE)));
			const toward: Vec3 = vec3(tx[k], ty[k], tz[k]);
			const vel: Vec3 = steered(vec3(vx[k], vy[k], vz[k]), toward, share);
			const animated: Vec3 = steered(vec3(ax[k], ay[k], az[k]), toward, share);
			vx[k] = vel.x;
			vy[k] = vel.y;
			vz[k] = vel.z;
			ax[k] = animated.x;
			ay[k] = animated.y;
			az[k] = animated.z;
		}
		for (let k = 0; limits && k < m; k++) {
			const r: float32 = unitDraw(seeds[k], DRAW_LIMIT);
			const vel: Vec3 = vec3(vx[k], vy[k], vz[k]);
			const animated: Vec3 = vec3(ax[k], ay[k], az[k]);
			let held: Vec3 = vel;
			if (sys.asset.limitVelocityOverLifetime.separateAxes) {
				const cap: Vec4f = vec4f(sys.curves.limitX.evaluate(tNs[k], r), sys.curves.limitY.evaluate(tNs[k], r), sys.curves.limitZ.evaluate(tNs[k], r), 1.0);
				held = intoSimulation(spaces, sys.asset.limitVelocityOverLifetime.space, ofBlock(limited(
					forBlock(outOfSimulation(spaces, sys.asset.limitVelocityOverLifetime.space, vel)),
					forBlock(outOfSimulation(spaces, sys.asset.limitVelocityOverLifetime.space, animated)), cap, sys.asset.limitVelocityOverLifetime.dampen, dts[k],
				)));
			} else {
				const cap: Vec4f = vec4f(sys.curves.limit.evaluate(tNs[k], r), 0.0, 0.0, 0.0);
				held = ofBlock(limited(forBlock(vel), forBlock(animated), cap, sys.asset.limitVelocityOverLifetime.dampen, dts[k]));
			}
			vx[k] = held.x;
			vy[k] = held.y;
			vz[k] = held.z;
		}
		if (keeps) {
			let to = sys.kept[KEPT_X * stride + at..KEPT_X * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = ax[k]; }
			to = sys.kept[KEPT_Y * stride + at..KEPT_Y * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = ay[k]; }
			to = sys.kept[KEPT_Z * stride + at..KEPT_Z * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = az[k]; }
			to = sys.kept[KEPT_SCALE * stride + at..KEPT_SCALE * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = scales[k]; }
			to = sys.kept[KEPT_SPIN * stride + at..KEPT_SPIN * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = noises ? spins[k] : 0.0; }
			to = sys.kept[KEPT_SIZE * stride + at..KEPT_SIZE * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = noises ? swells[k] : 1.0; }
			to = sys.kept[KEPT_LIFE * stride + at..KEPT_LIFE * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = tNs[k]; }
		}
		// speedModifier scales the displacement only; the stored velocity keeps its full value.
		for (let k = 0; k < m; k++) {
			ax[k] = vx[k] + ax[k];
			ay[k] = vy[k] + ay[k];
			az[k] = vz[k] + az[k];
		}
		for (let k = 0; sys.asset.space2D && k < m; k++) {
			az[k] = 0.0;
			vz[k] = 0.0;
		}
		{ let to = sys.data[VEL_X * stride + at..VEL_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = vx[k]; } }
		{ let to = sys.data[VEL_Y * stride + at..VEL_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = vy[k]; } }
		{ let to = sys.data[VEL_Z * stride + at..VEL_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = vz[k]; } }
		{ let to = sys.data[MOVE_X * stride + at..MOVE_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = ax[k]; } }
		{ let to = sys.data[MOVE_Y * stride + at..MOVE_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = ay[k]; } }
		{ let to = sys.data[MOVE_Z * stride + at..MOVE_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = az[k]; } }
		if (visits) { continue; }
		for (let k = 0; k < m; k++) {
			const reach: float32 = scales[k] * dts[k];
			px[k] = px[k] + ax[k] * reach;
			py[k] = py[k] + ay[k] * reach;
			pz[k] = pz[k] + az[k] * reach;
		}
		{ let to = sys.data[POS_X * stride + at..POS_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = px[k]; } }
		{ let to = sys.data[POS_Y * stride + at..POS_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = py[k]; } }
		{ let to = sys.data[POS_Z * stride + at..POS_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = pz[k]; } }
	}
	sys.count = visits ? visitParticles(sys, h, live0, surfaces, response, sdf, side, triggers, triggerAll) : live0;
	writeLooks(sys, h);
}

// Moves each particle and lets it meet what is counted one at a time: surfaces, triggers, the births
// it bears, its death and its trail. Returns the live count.
function visitParticles(
	ref sys: ParticleSystem, h: float32, aged: int32, surfaces: Vec<Vec4f>, response: Vec4f, sdf: SdfRows, side: float32,
	triggers: Vec<Vec4f>, triggerAll: uint32,
): int32 {
	const collides: boolean = sys.asset.collision.enabled;
	const triggered: boolean = sys.asset.trigger.enabled;
	const stride: int32 = sys.stride;
	let live: int32 = aged;
	let i: int32 = 0;
	while (i < live) {
		const seed: uint32 = sys.seeds[i];
		const lifetime: float32 = get(sys, LIFETIME, i);
		const pending: float32 = get(sys, PENDING, i);
		const dt: float32 = pending >= 0.0 ? pending : h;
		let age: float32 = get(sys, AGE, i);
		let dead: boolean = age > lifetime;
		if (dead && !sys.wantDeath) {
			endTrail(sys, i, age);
			live = live - 1;
			moveSlot(sys, live, i);
			continue;
		}
		const tN: float32 = sys.kept[KEPT_LIFE * stride + i];
		const speedScale: float32 = sys.kept[KEPT_SCALE * stride + i];
		const animated: Vec3 = vec3(sys.kept[KEPT_X * stride + i], sys.kept[KEPT_Y * stride + i], sys.kept[KEPT_Z * stride + i]);
		let vel: Vec3 = vec3(get(sys, VEL_X, i), get(sys, VEL_Y, i), get(sys, VEL_Z, i));
		let move: Vec3 = vec3(get(sys, MOVE_X, i), get(sys, MOVE_Y, i), get(sys, MOVE_Z, i));
		const start: Vec3 = vec3(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i));
		const displacement: Vec3 = move.scaled(speedScale * dt);
		let pos: Vec3 = start + displacement;
		if (collides && !dead) {
			const path: SweepPath = {
				start: forBlock(start), displacement: forBlock(displacement),
				radius: get(sys, SIZE_X, i) * 0.5 * sys.asset.collision.radiusScale,
			};
			let hit: Contact = sweep(path, surfaces);
			if (side != 0.0) { hit = nearer(hit, sweepSdf(path, sys.distanceField.texture, sdf, side)); }
			if (hit.surface != SURFACE_NONE) {
				const r: float32 = unitDraw(seed, DRAW_COLLISION);
				const values: Vec3f = vec3f(
					sys.curves.collisionBounce.evaluate(tN, r), sys.curves.collisionDampen.evaluate(tN, r),
					sys.curves.collisionLifetimeLoss.evaluate(tN, r),
				);
				const before: SimParticle = {
					position: forBlock(pos), velocity: forBlock(vel), move: forBlock(move), age, lifetime, pending,
				};
				const after: SimParticle = collided(before, forBlock(animated), path, hit, speedScale * dt, values, response);
				pos = ofBlock(after.position);
				vel = ofBlock(after.velocity);
				move = ofBlock(after.move);
				age = after.age;
				if (sys.wantCollision && hit.meets) {
					const contact: Vec3 = ofBlock(contactPoint(path, hit));
					sys.events.push({
						...eventOf(sys, i, SubEmitterType.Collision, contact, vel, dt * (1.0 - hit.fraction), saturate(age / lifetime)),
						normal: ofBlock(hit.normal), collider: hit.surface,
					});
				}
			}
		}
		if (triggered && !dead) {
			const radius: float32 = get(sys, SIZE_X, i) * 0.5 * sys.asset.trigger.radiusScale;
			const now: uint32 = overlaps(forBlock(pos), radius, triggers);
			const bits: TriggerBits = triggerBits(now, sys.inside[i], triggerAll);
			sys.inside[i] = now;
			// A particle born inside a collider enters it (tests/unity/goldens/trigger_enter_kill).
			dead = applyTrigger(sys, i, sys.asset.trigger.enter, TriggerEvent.Enter, bits.enter, pos, vel) || dead;
			dead = applyTrigger(sys, i, sys.asset.trigger.exit, TriggerEvent.Exit, bits.exit, pos, vel) || dead;
			dead = applyTrigger(sys, i, sys.asset.trigger.inside, TriggerEvent.Inside, bits.inside, pos, vel) || dead;
			dead = applyTrigger(sys, i, sys.asset.trigger.outside, TriggerEvent.Outside, bits.outside, pos, vel) || dead;
		}
		for (let b = 0; b < (sys.births.length as int32); b++) {
			emitBirth(sys, i, b, start, pos, vel, pending >= 0.0, tN, dt);
		}
		if (dead) {
			if (sys.wantDeath) {
				sys.events.push(eventOf(sys, i, SubEmitterType.Death, pos, vel, 0.0, 1.0));
			}
			endTrail(sys, i, age);
			live = live - 1;
			moveSlot(sys, live, i);
			continue;
		}
		if (sys.asset.modules.length == 0) { recordTrail(sys, i, pos, age); }
		put(sys, POS_X, i, pos.x);
		put(sys, POS_Y, i, pos.y);
		put(sys, POS_Z, i, pos.z);
		put(sys, VEL_X, i, vel.x);
		put(sys, VEL_Y, i, vel.y);
		put(sys, VEL_Z, i, vel.z);
		put(sys, MOVE_X, i, move.x);
		put(sys, MOVE_Y, i, move.y);
		put(sys, MOVE_Z, i, move.z);
		put(sys, AGE, i, age);
		i = i + 1;
	}
	return live;
}

// The angles, size, colour, sheet frame and custom data of every live particle at its age and speed.
function writeLooks(ref sys: ParticleSystem, h: float32): void {
	const stride: int32 = sys.stride;
	const live: int32 = sys.count;
	const keeps: boolean = sys.kept.length > 0;
	const noises: boolean = sys.asset.noise.enabled;
	const noiseTurns: boolean = sys.curves.noiseRotation.mode != CurveMode.Constant || sys.curves.noiseRotation.scalar != 0.0;
	const turns: boolean = sys.asset.rotationOverLifetime.enabled;
	const turnsBySpeed: boolean = sys.asset.rotationBySpeed.enabled;
	const sizesBySpeed: boolean = sys.asset.sizeBySpeed.enabled;
	const tintsBySpeed: boolean = sys.asset.colorBySpeed.enabled;
	const sheet: boolean = sys.asset.textureSheetAnimation.enabled;
	let seeds: uint32[BATCH] = [0];
	let ages: float32[BATCH] = [0.0]; let tNs: float32[BATCH] = [0.0]; let speeds: float32[BATCH] = [0.0];
	let x: float32[BATCH] = [0.0]; let y: float32[BATCH] = [0.0]; let z: float32[BATCH] = [0.0]; let w: float32[BATCH] = [0.0];
	let rs: float32[BATCH] = [0.0]; let us: float32[BATCH] = [0.0]; let by: float32[BATCH] = [0.0];
	let tint: ColorBatch = { r: [0.0], g: [0.0], b: [0.0], a: [0.0] };
	for (let at = 0; at < live; at += BATCH) {
		const m: int32 = batchSize(live, at);
		{ const from = sys.seeds[at..at + m]; for (let k = 0; k < m; k++) { seeds[k] = from[k]; } }
		{ const from = sys.data[AGE * stride + at..AGE * stride + at + m]; for (let k = 0; k < m; k++) { ages[k] = from[k]; } }
		{ const from = sys.data[LIFETIME * stride + at..LIFETIME * stride + at + m]; for (let k = 0; k < m; k++) { tNs[k] = from[k]; } }
		for (let k = 0; k < m; k++) { tNs[k] = saturate(ages[k] / tNs[k]); }
		if (turnsBySpeed || sizesBySpeed || tintsBySpeed || sheet) {
			{ const from = sys.data[MOVE_X * stride + at..MOVE_X * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
			{ const from = sys.data[MOVE_Y * stride + at..MOVE_Y * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
			{ const from = sys.data[MOVE_Z * stride + at..MOVE_Z * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
			for (let k = 0; k < m; k++) { speeds[k] = vec3(x[k], y[k], z[k]).length(); }
		}
		if (turns || turnsBySpeed || noises && noiseTurns) {
			{ const from = sys.data[PENDING * stride + at..PENDING * stride + at + m]; for (let k = 0; k < m; k++) { by[k] = from[k]; } }
			for (let k = 0; k < m; k++) {
				by[k] = by[k] >= 0.0 ? by[k] : h;
				us[k] = tNs[k];
				rs[k] = 0.0;
			}
			if (keeps) { const from = sys.kept[KEPT_LIFE * stride + at..KEPT_LIFE * stride + at + m]; for (let k = 0; k < m; k++) { us[k] = from[k]; } }
			if (noises) { const from = sys.kept[KEPT_SPIN * stride + at..KEPT_SPIN * stride + at + m]; for (let k = 0; k < m; k++) { rs[k] = from[k]; } }
			turnBatch(sys, at, m, seeds, us, speeds, by, rs);
		}
		{ const from = sys.data[START_SIZE_X * stride + at..START_SIZE_X * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
		{ const from = sys.data[START_SIZE_Y * stride + at..START_SIZE_Y * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
		{ const from = sys.data[START_SIZE_Z * stride + at..START_SIZE_Z * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
		if (noises) {
			const from = sys.kept[KEPT_SIZE * stride + at..KEPT_SIZE * stride + at + m];
			for (let k = 0; k < m; k++) {
				x[k] = x[k] * from[k];
				y[k] = y[k] * from[k];
				z[k] = z[k] * from[k];
			}
		}
		if (sys.asset.sizeOverLifetime.enabled) {
			const separate: boolean = sys.asset.sizeOverLifetime.separateAxes;
			for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], DRAW_SIZE_LIFE); }
			evaluateBatch(sys.curves.sizeX, tNs, rs, m, by);
			for (let k = 0; k < m; k++) { x[k] = x[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeY, tNs, rs, m, by); }
			for (let k = 0; k < m; k++) { y[k] = y[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeZ, tNs, rs, m, by); }
			for (let k = 0; k < m; k++) { z[k] = z[k] * by[k]; }
		}
		if (sizesBySpeed) {
			const separate: boolean = sys.asset.sizeBySpeed.separateAxes;
			for (let k = 0; k < m; k++) {
				rs[k] = unitDraw(seeds[k], DRAW_SIZE_SPEED);
				us[k] = within(sys.asset.sizeBySpeed.range, speeds[k]);
			}
			evaluateBatch(sys.curves.sizeBySpeedX, us, rs, m, by);
			for (let k = 0; k < m; k++) { x[k] = x[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeBySpeedY, us, rs, m, by); }
			for (let k = 0; k < m; k++) { y[k] = y[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeBySpeedZ, us, rs, m, by); }
			for (let k = 0; k < m; k++) { z[k] = z[k] * by[k]; }
		}
		{ let to = sys.data[SIZE_X * stride + at..SIZE_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = x[k]; } }
		{ let to = sys.data[SIZE_Y * stride + at..SIZE_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = y[k]; } }
		{ let to = sys.data[SIZE_Z * stride + at..SIZE_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = z[k]; } }
		{ const from = sys.data[START_R * stride + at..START_R * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
		{ const from = sys.data[START_G * stride + at..START_G * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
		{ const from = sys.data[START_B * stride + at..START_B * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
		{ const from = sys.data[START_A * stride + at..START_A * stride + at + m]; for (let k = 0; k < m; k++) { w[k] = from[k]; } }
		for (let pass = 0; pass < 2; pass++) {
			if (!(pass == 0 ? sys.asset.colorOverLifetime.enabled : tintsBySpeed)) { continue; }
			const stream: uint32 = pass == 0 ? DRAW_COLOR_LIFE : DRAW_COLOR_SPEED;
			for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], stream); }
			if (pass == 0) {
				evaluateBatch(sys.asset.colorOverLifetime.color, tNs, rs, m, tint);
			} else {
				for (let k = 0; k < m; k++) { us[k] = within(sys.asset.colorBySpeed.range, speeds[k]); }
				evaluateBatch(sys.asset.colorBySpeed.color, us, rs, m, tint);
			}
			for (let k = 0; k < m; k++) {
				x[k] = x[k] * tint.r[k];
				y[k] = y[k] * tint.g[k];
				z[k] = z[k] * tint.b[k];
				w[k] = w[k] * tint.a[k];
			}
		}
		{ let to = sys.data[COLOR_R * stride + at..COLOR_R * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = x[k]; } }
		{ let to = sys.data[COLOR_G * stride + at..COLOR_G * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = y[k]; } }
		{ let to = sys.data[COLOR_B * stride + at..COLOR_B * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = z[k]; } }
		{ let to = sys.data[COLOR_A * stride + at..COLOR_A * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = w[k]; } }
		for (let k = 0; sheet && k < m; k++) { put(sys, FRAME, at + k, frameAt(sys, seeds[k], tNs[k], ages[k], speeds[k])); }
		for (let k = 0; sys.asset.customData.enabled && k < m; k++) {
			writeCustom(sys, at + k, false, tNs[k], seeds[k]);
			writeCustom(sys, at + k, true, tNs[k], seeds[k] + 1);
		}
		let born = sys.data[PENDING * stride + at..PENDING * stride + at + m];
		for (let k = 0; k < m; k++) { born[k] = -1.0; }
	}
}

function recordTrail(ref sys: ParticleSystem, i: int32, at: Vec3, age: float32): void {
	if (sys.trails.perSlot > 0 && hasTrail(sys, i)) {
		const kept: Vec3 = trailsMoved(sys) ? at * emitterAt(sys, 0.0) : at;
		sys.trails.record(i, kept, age, trailSeconds(sys, i), sys.asset.trails.minVertexDistance);
	}
}

// Whether a particle's points are kept in another space than the particle: a local system whose
// trails stay in the world, where trail.ms reads them back as they are.
function trailsMoved(sys: ParticleSystem): boolean {
	return sys.asset.trails.worldSpace && sys.asset.main.simulationSpace != SimulationSpace.World;
}

// The app's modules over the particles the asset's own left alive. One they age past its lifetime leaves
// on the next step.
function runModules(ref sys: ParticleSystem, h: float32): void {
	for (const use of sys.asset.modules) {
		for (let i = 0; i < sys.count; i++) {
			const p: SimParticle = moduleParticle(sys, i);
			keepModule(sys, i, runParticleModule(use.module, p, moduleInput(sys, use, i, p, h)));
		}
	}
	recordModuleTrails(sys);
}

export function moduleParticle(sys: ParticleSystem, i: int32): SimParticle {
	return {
		position: vec3f(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i)),
		velocity: vec3f(get(sys, VEL_X, i), get(sys, VEL_Y, i), get(sys, VEL_Z, i)),
		move: vec3f(0.0, 0.0, 0.0), age: get(sys, AGE, i), lifetime: get(sys, LIFETIME, i), pending: -1.0,
	};
}

export function moduleInput(sys: ParticleSystem, use: ModuleUse, i: int32, p: SimParticle, h: float32): ModuleInput {
	return {
		dt: h, time: moduleTime(sys), tN: saturate(p.age / p.lifetime), seed: sys.seeds[i],
		a: use.values[0], b: use.values[1], c: use.values[2], d: use.values[3],
	};
}

export function keepModule(ref sys: ParticleSystem, i: int32, after: SimParticle): void {
	put(sys, POS_X, i, after.position.x);
	put(sys, POS_Y, i, after.position.y);
	put(sys, POS_Z, i, after.position.z);
	put(sys, VEL_X, i, after.velocity.x);
	put(sys, VEL_Y, i, after.velocity.y);
	put(sys, VEL_Z, i, after.velocity.z);
	put(sys, AGE, i, after.age);
}

// The trail points of a step whose modules had the last word on where a particle is.
export function recordModuleTrails(ref sys: ParticleSystem): void {
	if (sys.asset.modules.length == 0) { return; }
	for (let i = 0; i < sys.count; i++) {
		recordTrail(sys, i, vec3(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i)), get(sys, AGE, i));
	}
}

// Seconds since the system began to play, its cycles counted.
function moduleTime(sys: ParticleSystem): float32 {
	return ((sys.cycle as float64) * (sys.asset.main.duration as float64) + sys.time) as float32;
}

// The seconds between two points of a trail when every step records one.
export function trailStep(sys: ParticleSystem): float64 {
	return sys.clock.fixedStep > 0.0 ? sys.clock.fixedStep : DEFAULT_STEP;
}

// Whether the Trails module's ratio gave particle `i` a trail.
export function hasTrail(sys: ParticleSystem, i: int32): boolean {
	return unitDraw(sys.seeds[i], DRAW_TRAIL) < sys.asset.trails.ratio;
}

// How long particle `i`'s trail points live: a share of its lifetime, scaled by its size when
// the module asks.
export function trailSeconds(sys: ParticleSystem, i: int32): float32 {
	const t: Borrow<TrailModule> = sys.asset.trails;
	return pointSeconds(
		sys.curves.trailLifetime.evaluate(0.0, unitDraw(sys.seeds[i], DRAW_TRAIL_LIFETIME)), get(sys, LIFETIME, i),
		get(sys, SIZE_X, i), t.sizeAffectsLifetime ? 1.0 : 0.0,
	);
}

// A dying particle's trail drains on its own when it outlives the particle, else goes with it.
function endTrail(ref sys: ParticleSystem, i: int32, age: float32): void {
	if (sys.trails.perSlot == 0) { return; }
	if (!sys.asset.trails.dieWithParticles && hasTrail(sys, i)) {
		sys.trails.orphan(i, age, trailSeconds(sys, i),
			{ r: get(sys, COLOR_R, i), g: get(sys, COLOR_G, i), b: get(sys, COLOR_B, i), a: get(sys, COLOR_A, i) },
			get(sys, SIZE_X, i), get(sys, LIFETIME, i), sys.seeds[i]);
	} else {
		sys.trails.clearSlot(i);
	}
}

function allBits(n: int32): uint32 {
	return n >= 32 ? 0xFFFFFFFF : ((1 as uint32) << (n as uint32)) - 1;
}

// One trigger event type for the colliders in `bits`: Kill reports death, Callback records an
// event for the app and the Trigger sub-emitters.
function applyTrigger(
	ref sys: ParticleSystem, i: int32, action: TriggerAction, kind: TriggerEvent, bits: uint32, pos: Vec3,
	vel: Vec3,
): boolean {
	if (bits == 0) { return false; }
	return match (action) {
		TriggerAction.Ignore => false,
		TriggerAction.Kill => true,
		TriggerAction.Callback => {
			let collider: int32 = 0;
			while (((bits >> (collider as uint32)) & 1) == 0) { collider = collider + 1; }
			sys.events.push({
				...eventOf(sys, i, SubEmitterType.Trigger, pos, vel, 0.0, 0.0),
				trigger: kind, collider: collider,
			});
			return false;
		},
	};
}

// A Birth link's children for one parent particle this step: the child's bursts when the parent
// is born, then its rate over time and distance carried per parent (Unity's m_EmitAccumulator).
function emitBirth(
	ref sys: ParticleSystem, i: int32, b: int32, from: Vec3, to: Vec3, vel: Vec3, born: boolean, tN: float32,
	dt: float32,
): void {
	if (born) {
		sys.events.push({ ...eventOf(sys, i, SubEmitterType.Birth, from, vel, dt, tN), link: b });
	}
	const r: float32 = unitDraw(sys.seeds[i], DRAW_BIRTH);
	const carry: float32 = get(sys, BIRTH_CARRY + b, i)
		+ sys.births[b].rate.evaluate(tN, r) * dt + sys.births[b].distanceRate.evaluate(tN, r) * (to - from).length();
	const n: int32 = Math.floor(carry as float64) as int32;
	put(sys, BIRTH_CARRY + b, i, carry - (n as float32));
	if (n > 0) {
		sys.events.push({ ...eventOf(sys, i, SubEmitterType.Birth, to, vel, dt, tN), link: b, count: n, from: from });
	}
}

function moveSlot(ref sys: ParticleSystem, from: int32, to: int32): void {
	const stride: int32 = sys.stride;
	let column = sys.data[0..PARTICLE_COLUMNS * stride];
	let base: int32 = 0;
	for (let col = 0; col < PARTICLE_COLUMNS; col++) {
		column[base + to] = column[base + from];
		base += stride;
	}
	for (let col = 0; col < KEPT_COLUMNS && sys.kept.length > 0; col++) {
		sys.kept[col * sys.stride + to] = sys.kept[col * sys.stride + from];
	}
	sys.seeds[to] = sys.seeds[from];
	sys.inside[to] = sys.inside[from];
	if (sys.trails.perSlot > 0) { sys.trails.moveSlot(from, to); }
}

// Turns the batch at `at` by its spins, radians a second about z from the noise, and the angular
// velocities of rotation over lifetime and by speed, integrated per step.
function turnBatch(
	ref sys: ParticleSystem, at: int32, m: int32, seeds: uint32[BATCH], tNs: float32[BATCH], speeds: float32[BATCH],
	dts: float32[BATCH], spins: float32[BATCH],
): void {
	const stride: int32 = sys.stride;
	const asset: Borrow<ParticleSystemAsset> = sys.asset;
	const overLife: boolean = asset.rotationOverLifetime.enabled;
	const bySpeed: boolean = asset.rotationBySpeed.enabled;
	const flips: boolean = asset.main.flipRotation > 0.0;
	let rs: float32[BATCH] = [0.0]; let us: float32[BATCH] = [0.0]; let by: float32[BATCH] = [0.0];
	let wx: float32[BATCH] = [0.0]; let wy: float32[BATCH] = [0.0]; let wz: float32[BATCH] = [0.0];
	for (let k = 0; k < m; k++) { wz[k] = spins[k]; }
	if (overLife) {
		for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], DRAW_ROTATION_LIFE); }
		evaluateBatch(sys.curves.rotationZ, tNs, rs, m, by);
		for (let k = 0; k < m; k++) { wz[k] = wz[k] + by[k]; }
		if (asset.rotationOverLifetime.separateAxes) {
			evaluateBatch(sys.curves.rotationX, tNs, rs, m, wx);
			evaluateBatch(sys.curves.rotationY, tNs, rs, m, wy);
		}
	}
	if (bySpeed) {
		for (let k = 0; k < m; k++) {
			rs[k] = unitDraw(seeds[k], DRAW_ROTATION_SPEED);
			us[k] = within(asset.rotationBySpeed.range, speeds[k]);
		}
		evaluateBatch(sys.curves.rotationBySpeedZ, us, rs, m, by);
		for (let k = 0; k < m; k++) { wz[k] = wz[k] + by[k]; }
		if (asset.rotationBySpeed.separateAxes) {
			evaluateBatch(sys.curves.rotationBySpeedX, us, rs, m, by);
			for (let k = 0; k < m; k++) { wx[k] = wx[k] + by[k]; }
			evaluateBatch(sys.curves.rotationBySpeedY, us, rs, m, by);
			for (let k = 0; k < m; k++) { wy[k] = wy[k] + by[k]; }
		}
	}
	let x: float32[BATCH] = [0.0]; let y: float32[BATCH] = [0.0]; let z: float32[BATCH] = [0.0];
	{ const from = sys.data[ROT_X * stride + at..ROT_X * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
	{ const from = sys.data[ROT_Y * stride + at..ROT_Y * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
	{ const from = sys.data[ROT_Z * stride + at..ROT_Z * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
	for (let k = 0; k < m; k++) {
		const angles: Vec3f = turned(
			vec3f(x[k], y[k], z[k]), vec3f(wx[k], wy[k], wz[k]), flips ? rotationSign(seeds[k], asset.main.flipRotation) : 1.0, dts[k],
		);
		x[k] = angles.x;
		y[k] = angles.y;
		z[k] = angles.z;
	}
	{ let to = sys.data[ROT_X * stride + at..ROT_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = x[k]; } }
	{ let to = sys.data[ROT_Y * stride + at..ROT_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = y[k]; } }
	{ let to = sys.data[ROT_Z * stride + at..ROT_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = z[k]; } }
}

// Texture Sheet Animation: the frame over lifetime, by speed or at a frame rate, offset by the
// start frame and confined to one row in SingleRow mode.
function frameAt(sys: ParticleSystem, seed: uint32, tN: float32, age: float32, speed: float32): float32 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const module: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const sheet: SheetRows = sheetRows(module);
	return sheetFrame(
		sheet, seed, c.frameOverTime.evaluate(sheetTime(tN, sheet.mode.y), unitDraw(seed, DRAW_FRAME)),
		c.startFrame.evaluate(0.0, unitDraw(seed, DRAW_START_FRAME)), age, speed,
	);
}

// Custom data stream one, or two when `second`.
function writeCustom(ref sys: ParticleSystem, i: int32, second: boolean, tN: float32, seed: uint32): void {
	const mode: CustomDataMode = second ? sys.asset.customData.second.mode : sys.asset.customData.first.mode;
	if (mode == CustomDataMode.Disabled) { return; }
	const r: float32 = unitDraw(seed, DRAW_CUSTOM);
	const first: int32 = second ? CUSTOM2_X : CUSTOM1_X;
	let v: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
	if (mode == CustomDataMode.Color) {
		const color: ParticleColor = second ?
			sys.asset.customData.second.color.evaluate(tN, r) : sys.asset.customData.first.color.evaluate(tN, r);
		v = vec4f(color.r, color.g, color.b, color.a);
	} else if (second) {
		v = vec4f(
			sys.curves.custom2X.evaluate(tN, r), sys.curves.custom2Y.evaluate(tN, r), sys.curves.custom2Z.evaluate(tN, r),
			sys.curves.custom2W.evaluate(tN, r),
		);
	} else {
		v = vec4f(
			sys.curves.custom1X.evaluate(tN, r), sys.curves.custom1Y.evaluate(tN, r), sys.curves.custom1Z.evaluate(tN, r),
			sys.curves.custom1W.evaluate(tN, r),
		);
	}
	put(sys, first, i, v.x);
	put(sys, first + 1, i, v.y);
	put(sys, first + 2, i, v.z);
	put(sys, first + 3, i, v.w);
}

// ---- what a GPU step reads, on compute and on WebGL2's capture alike ----

when (!((android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser || (webgl2 && js))) {
	import { SimStep } from "./simBlocks";
	import { SimCurves, simCurves } from "./simTables";
	import { vec3f } from "../shader/std";

	function simStepOf(ref sys: ParticleSystem, h: float32, looks: SimCurves, events: int32, ribbons: int32): SimStep {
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
	function endOfStep(ref sys: ParticleSystem, h: float32, quiet: float32): float32 {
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
}

// ---- the GPU target (simTarget.ms chose it; gpuExecutor.ms runs it) ----

// A build whose deviceCompute is constantly false (simTarget.ms, the same condition) carries none of
// this.
when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	import {
		GpuSimState, GpuStepPlan, GpuUpdate, WANTS_BIRTH, WANTS_COLLISION, WANTS_DEATH, endPart, firstPart, planStep, recordPart,
	} from "./gpuExecutor";
	import { GpuOrdered, GpuTurns, add, isEmpty, taken } from "./gpuTurns";
	import { GpuLink, emitGpu } from "./gpuEvents";
	import {
		DrawView, GpuOrder, GpuStream, MeshStream, orderGpu, writeMeshesGpu, writePointsGpu, writeVisualsGpu,
	} from "./gpuDraw";
	import { Seen, everything } from "./gpuCull";
	import { GpuTrails, TrailView, recordTrailsGpu, writeTrailsGpu } from "./gpuTrails";
	import { GpuInteraction, freeInteraction, gather, inTable, placePatches, updateOf, waitingVolume } from "./gpuInteract";
	import { runModuleGpu } from "./particleModule";
	import { DepthCamera, seenFrom } from "./sceneDepth";
	import { colliderTable, depthRows, fieldTable } from "./collision";
	import { noDepth } from "./collisionBlock";
	import { trailGap } from "./trailTables";
	import { meshRows } from "./meshBlock";
	import { visualRows } from "./visual";
	import { contextGeneration } from "../gpu/door";
	import { beginComputePass, endComputePass } from "../gpu/doorCompute";
	import { doorBeforeSubmit } from "../gpu/doorGpu";

	let gpuSims: Vec<GpuSimState> = [];
	let gpuSimGenerations: Vec<int32> = [];
	let gpuSimFree: Vec<int32> = [];
	let gpuSimCurves: Vec<SimCurves> = [];
	// Seconds since each system's last spawn.
	let gpuSimQuiet: Vec<float32> = [];
	let gpuSimOrders: Vec<GpuOrder> = [];
	let gpuSimInteractions: Vec<GpuInteraction> = [];
	// Each system's trails in gpuTrails, -1 without any.
	let gpuSimTrails: Vec<int32> = [];
	let gpuTrails: Vec<GpuTrails> = [];
	let gpuTrailsFree: Vec<int32> = [];

	function openTrails(sys: ParticleSystem): int32 {
		const asset: Borrow<ParticleSystemAsset> = sys.asset;
		if (!asset.trails.enabled) { return -1; }
		const c: Borrow<CompiledCurves> = sys.curves;
		const gap = trailGap(asset, c, sys.capacity, trailStep(sys));
		if (gap != "") {
			console.log(`particles: the GPU target opened for ${gap}; its fixedStep changed after the target was chosen`);
			unreachable;
		}
		const made = GpuTrails.create(asset, c, sys.capacity, trailStep(sys));
		if (gpuTrailsFree.length > 0) {
			const at: int32 = gpuTrailsFree.pop() as int32;
			gpuTrails[at] = made;
			return at;
		}
		gpuTrails.push(made);
		return (gpuTrails.length as int32) - 1;
	}

	// The kinds of event the system's sub-emitters wait for.
	function eventsOf(sys: ParticleSystem): int32 {
		return (sys.births.length > 0 ? WANTS_BIRTH : 0) + (sys.wantCollision ? WANTS_COLLISION : 0) +
			(sys.wantDeath ? WANTS_DEATH : 0);
	}

	// Makes the GPU target's buffers for a system that has none.
	export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }

	// openGpuTarget for a system held in an array: the caller keeps the number, and no reference to the
	// system crosses the device.
	export function gpuTargetFor(sys: ParticleSystem): int32 {
		const looks = simCurves(sys.asset, sys.curves);
		if (!looks.ok) {
			console.log(`particles: the GPU target opened for an asset whose looks do not fit: ${looks.error}`);
			unreachable;
		}
		let sim = GpuSimState.create(sys.capacity, eventsOf(sys), sys.bears);
		sim.spawned = sys.spawned;
		if (gpuSimFree.length > 0) {
			const at: int32 = gpuSimFree.pop() as int32;
			gpuSims[at] = sim;
			gpuSimGenerations[at] = contextGeneration();
			gpuSimCurves[at] = looks.value;
			gpuSimQuiet[at] = 0.0;
			gpuSimOrders[at] = GpuOrder.none();
			gpuSimInteractions[at] = GpuInteraction.create(sys.asset);
			gpuSimTrails[at] = openTrails(sys);
			return at;
		}
		gpuSims.push(sim);
		gpuSimGenerations.push(contextGeneration());
		gpuSimCurves.push(looks.value);
		gpuSimQuiet.push(0.0);
		gpuSimOrders.push(GpuOrder.none());
		gpuSimInteractions.push(GpuInteraction.create(sys.asset));
		gpuSimTrails.push(openTrails(sys));
		return (gpuSims.length as int32) - 1;
	}

	// Frees the GPU target's buffers; a later playSystem makes them again.
	export function closeGpuTarget(ref sys: ParticleSystem): void {
		freeGpuTarget(leaveGpuTarget(sys));
	}

	// closeGpuTarget in two, for a system held in an array.
	export function leaveGpuTarget(ref sys: ParticleSystem): int32 {
		const at: int32 = sys.gpuSim;
		sys.gpuSim = -1;
		return at;
	}

	export function freeGpuTarget(at: int32): void {
		if (at < 0) { return; }
		if (!waiting.isEmpty()) {
			leaving.push(at);
			return;
		}
		const trails: int32 = gpuSimTrails[at];
		if (gpuSimGenerations[at] == contextGeneration()) {
			gpuSims[at].destroy();
			let order = gpuSimOrders[at];
			order.destroy();
			let met = gpuSimInteractions[at];
			freeInteraction(met);
			if (trails >= 0) { gpuTrails[trails].destroy(); }
		}
		if (trails >= 0) { gpuTrailsFree.push(trails); }
		gpuSimFree.push(at);
	}

	// What one step asks of the GPU, made without it: the runs advanceEmitter left and the system's
	// frame, so a caller holding its systems in an array takes no reference across the device.
	export struct GpuStep {
		sim: int32;
		step: SimStep;
		modules: Vec<ModuleUse>;
		// moduleTime of the system.
		time: float32;
		// From the simulation's space to the one the step's trail points are kept in.
		trailPlace: Mat4;
	}

	// How many ribbons a system's particles join, 0 when its trails are not ribbons.
	function ribbonsOf(sys: ParticleSystem): int32 {
		const trails: Borrow<TrailModule> = sys.asset.trails;
		if (!trails.enabled || trails.mode != TrailMode.Ribbon) { return 0; }
		return trails.ribbonCount > 1 ? trails.ribbonCount : 1;
	}

	function gpuStepOf(ref sys: ParticleSystem, h: float32): GpuStep {
		const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
		const at: int32 = sys.gpuSim;
		const step = simStepOf(sys, h, gpuSimCurves[at], eventsOf(sys), ribbonsOf(sys));
		gpuSimQuiet[at] = endOfStep(sys, h, gpuSimQuiet[at]);
		if (gpuSimInteractions[sys.gpuSim].needed) { meetSurroundings(sys, local); }
		const trailPlace: Mat4 = trailsMoved(sys) ? emitterAt(sys, 0.0) : identity();
		return { sim: sys.gpuSim, step, modules: sys.asset.modules, time: moduleTime(sys), trailPlace };
	}

	function meetSurroundings(ref sys: ParticleSystem, local: boolean): void {
		requireVolumes(sys.asset, sys.vectorField, sys.distanceField);
		const reads: boolean = readsDistanceField(sys.asset);
		const seen: boolean = cpuSimGap(sys.asset) != "" && sys.sceneDepth.view != 0;
		const camera: DepthCamera = local ? seenFrom(sys.sceneDepth.camera, sys.world) : sys.sceneDepth.camera;
		gather(
			gpuSimInteractions[sys.gpuSim], inTable(colliderTable(sys.asset, sys.colliders)),
			inTable(fieldTable(
				sys.asset, sys.forceFields, vectorFieldRows(sys.asset.vectorField, sys.vectorField),
				sdfRows(reads, sys.distanceField),
			)),
			seen ? depthRows(camera, sys.asset.collision.depthThickness) : noDepth(), seen ? sys.sceneDepth.view : 0,
		);
		if (gpuSimInteractions[sys.gpuSim].patchesAt != sys.patchesAt || gpuSimGenerations[sys.gpuSim] != contextGeneration()) {
			let met = gpuSimInteractions[sys.gpuSim];
			placePatches(met, sys.patches, sys.patchesAt, gpuSimGenerations[sys.gpuSim] == contextGeneration());
			gpuSimInteractions[sys.gpuSim] = met;
		}
		const lost: boolean = gpuSimGenerations[sys.gpuSim] != contextGeneration();
		if (sys.asset.vectorField.enabled && (lost || gpuSimInteractions[sys.gpuSim].vectorField.view == 0)) {
			gpuSimInteractions[sys.gpuSim].vectorField = waitingVolume(sys.vectorField.texture);
		}
		if (reads && (lost || gpuSimInteractions[sys.gpuSim].distanceField.view == 0)) {
			gpuSimInteractions[sys.gpuSim].distanceField = waitingVolume(sys.distanceField.texture);
		}
	}

	// Work of the frame not recorded yet: a step of system `sim` with its app modules and trail points, or,
	// with a link, the events of `sim`'s last step handed to `child`. `state` is the system as the work
	// left it, because a later step of the frame swaps its lists.
	struct GpuWork {
		sim: int32;
		state: GpuSimState;
		plan: GpuStepPlan | null;
		update: GpuUpdate | null;
		modules: Vec<ModuleUse>;
		dt: float32;
		time: float32;
		trailPlace: Mat4;
		link: GpuLink | null;
		child: int32;
		stepIndex: uint32;
	}

	let waiting: GpuTurns<GpuWork> = { works: [], entries: [], last: [], turns: 0 };
	// The context the work was made in.
	let waitingFor: int32 = -1;
	let recordsBeforeSubmit: boolean = false;
	// Systems freed while their work waits.
	let leaving: Vec<int32> = [];

	function wait(work: GpuWork, parts: int32): void {
		if (waitingFor != contextGeneration()) {
			waitingFor = contextGeneration();
			waiting = { works: [], entries: [], last: [], turns: 0 };
		}
		if (!recordsBeforeSubmit) {
			recordsBeforeSubmit = true;
			doorBeforeSubmit(recordWaiting);
		}
		waiting.add(work, parts, work.sim, work.child);
	}

	// Records the work that waits, the systems side by side. Whatever reads a system's particles on the GPU
	// asks for it first, and the frame's submit does last.
	export function recordWaiting(): void {
		if (waiting.isEmpty()) { return; }
		const now: GpuOrdered<GpuWork> = waiting.taken();
		if (waitingFor == contextGeneration()) {
			for (const turn of now.order) { recordWork(now.works[turn.work], turn.part); }
		}
		for (const at of leaving) { freeGpuTarget(at); }
		leaving.length = 0;
	}

	function recordWork(w: Borrow<GpuWork>, part: int32): void {
		const link = w.link;
		if (link !== null) {
			emitGpu(w.state, gpuSims[w.child], link, w.stepIndex);
			return;
		}
		const plan = w.plan;
		if (plan === null) { return; }
		const at: int32 = plan.firstPart() + part;
		const module: int32 = at - plan.endPart();
		if (module < 0) {
			beginComputePass();
			recordPart(plan, at, gpuSimCurves[w.sim], w.update);
			endComputePass();
		} else if (module < (w.modules.length as int32)) {
			runModuleGpu(w.state, w.modules[module].module, w.modules[module].values, w.dt, w.time);
		} else {
			recordTrailsGpu(gpuTrails[gpuSimTrails[w.sim]], w.state, w.dt, w.trailPlace);
		}
	}

	// Takes the step. A context loss takes the particles with it; the system then starts again empty.
	export function runGpuStep(s: GpuStep): void {
		let sim = gpuSims[s.sim];
		if (gpuSimGenerations[s.sim] != contextGeneration()) {
			sim = GpuSimState.create(sim.capacity, s.step.events, sim.bears);
			sim.spawned = gpuSims[s.sim].spawned;
			gpuSimGenerations[s.sim] = contextGeneration();
			gpuSimOrders[s.sim] = GpuOrder.none();
			if (gpuSimTrails[s.sim] >= 0) { gpuTrails[gpuSimTrails[s.sim]] = gpuTrails[gpuSimTrails[s.sim]].remade(); }
		}
		let update: GpuUpdate | null = null;
		if (gpuSimInteractions[s.sim].needed) {
			let met = gpuSimInteractions[s.sim];
			update = updateOf(met);
			gpuSimInteractions[s.sim] = met;
		}
		const plan: GpuStepPlan = planStep(sim, s.step);
		gpuSims[s.sim] = sim;
		const parts: int32 = plan.endPart() - plan.firstPart() + (s.modules.length as int32) + (gpuSimTrails[s.sim] >= 0 ? 1 : 0);
		wait({
			sim: s.sim, state: sim, plan, update, modules: s.modules, dt: s.step.dt, time: s.time, trailPlace: s.trailPlace,
			link: null, child: -1, stepIndex: 0,
		}, parts);
	}

	function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
		if (sys.gpuSim < 0) { return; }
		const step: GpuStep = gpuStepOf(sys, h);
		runGpuStep(step);
	}

	// The frame's step `k` of a GPU-target system, its emitter advanced on the CPU; runGpuStep records it.
	export function advanceForGpu(ref sys: ParticleSystem, frame: FrameSteps, k: int32): GpuStep {
		const h: float64 = enterStep(sys, frame, k);
		advanceEmitter(sys, h);
		return gpuStepOf(sys, h as float32);
	}

	// Hands the events of the system `parent`'s last step, numbered `stepIndex`, to the sub-emitter
	// `link`, before the system `child` steps; both are their gpuSim.
	export function emitWithinGpu(parent: int32, child: int32, link: GpuLink, stepIndex: uint32): void {
		wait({
			sim: parent, state: gpuSims[parent], plan: null, update: null, modules: [], dt: 0.0, time: 0.0, trailPlace: identity(),
			link, child, stepIndex,
		}, 1);
	}

	// The executor holding a GPU-target system's particles.
	export function gpuTargetOf(sys: ParticleSystem): GpuSimState {
		recordWaiting();
		return gpuSims[sys.gpuSim];
	}

	function drawViewOf(sys: ParticleSystem, eye: Vec3, forward: Vec3, seen: Seen = everything()): DrawView {
		const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
		return {
			sort: sys.asset.renderer.sortMode, eye, forward, toWorld: axisRows(local ? sys.world : identity()), seen,
		};
	}

	// How far a particle's quad reaches: the pivot moves it by its sizes, a stretch draws it out behind the
	// particle. A least size on screen reaches as far as the camera is away, so nothing is left out then.
	function seenBy(sys: ParticleSystem, planes: Vec<Vec4>, cameraVelocity: Vec3): Seen {
		const renderer: Borrow<RendererModule> = sys.asset.renderer;
		if (planes.length == 0 || renderer.minParticleSize > 0.0) { return everything(); }
		const stretch: boolean = renderer.renderMode == RenderMode.Stretch;
		return {
			planes,
			reach: vec4f(
				1.0 + 2.0 * renderer.pivot.length(), stretch ? Math.abs(renderer.lengthScale) as float32 : 0.0,
				stretch ? Math.abs(renderer.velocityScale) as float32 : 0.0,
				stretch ? cameraVelocity.scaled(renderer.cameraVelocityScale).length() : 0.0,
			),
		};
	}

	// Writes the GPU target's particles into `stream` as Program.Particle instances, in the order
	// sortMode draws them seen from `eye` along `forward`; a view's six `planes`, facing in, leave out what
	// none of it shows.
	export function writeGpuTargetPoints(
		sys: ParticleSystem, eye: Vec3, forward: Vec3, stream: GpuStream, planes: Vec<Vec4> = [],
	): void {
		if (sys.gpuSim < 0) { return; }
		recordWaiting();
		let order = gpuSimOrders[sys.gpuSim];
		const seen: Seen = planes.length == 0 ? everything() : { planes, reach: vec4f(1.0, 0.0, 0.0, 0.0) };
		writePointsGpu(order, gpuSims[sys.gpuSim], drawViewOf(sys, eye, forward, seen), stream);
		gpuSimOrders[sys.gpuSim] = order;
	}

	// The same as Program.ParticleVisual instances, the sheet's frames laid over `tile`.
	export function writeGpuTargetVisuals(
		sys: ParticleSystem, eye: Vec3, forward: Vec3, tile: Vec4f, cameraVelocity: Vec3, stream: GpuStream,
		planes: Vec<Vec4> = [],
	): void {
		if (sys.gpuSim < 0) { return; }
		recordWaiting();
		const readsMove: boolean = gpuSimCurves[sys.gpuSim].speedLooks.z == 1.0;
		const rows = visualRows(sys.asset, sys.world, readsMove, tile, cameraVelocity);
		let order = gpuSimOrders[sys.gpuSim];
		writeVisualsGpu(order, gpuSims[sys.gpuSim], drawViewOf(sys, eye, forward, seenBy(sys, planes, cameraVelocity)), rows, stream);
		gpuSimOrders[sys.gpuSim] = order;
	}

	// The segments the system's trails can draw, 0 without trails.
	export function gpuTrailSegments(sys: ParticleSystem): int32 {
		return sys.gpuSim < 0 || gpuSimTrails[sys.gpuSim] < 0 ? 0 : gpuTrails[gpuSimTrails[sys.gpuSim]].segmentCapacity();
	}

	// Writes the trails into `stream`, which holds gpuTrailSegments ParticleVisual instances, a quad per
	// segment as particleWriter.ms writeTrails writes them; a ribbon joins its particles oldest first.
	export function writeGpuTargetTrails(sys: ParticleSystem, right: Vec3, up: Vec3, tile: Vec4f, stream: GpuStream): void {
		if (sys.gpuSim < 0 || gpuSimTrails[sys.gpuSim] < 0) { return; }
		recordWaiting();
		const trails = gpuTrails[gpuSimTrails[sys.gpuSim]];
		let slots: uint32 = 0;
		if (trails.isRibbon()) {
			const zero = vec3(0.0, 0.0, 0.0);
			let order = gpuSimOrders[sys.gpuSim];
			slots = orderGpu(order, gpuSims[sys.gpuSim], {
				...drawViewOf(sys, zero, zero), sort: ParticleSortMode.OldestInFront,
			});
			gpuSimOrders[sys.gpuSim] = order;
		}
		const view: TrailView = { world: sys.world, right, up, tile };
		writeTrailsGpu(trails, gpuSims[sys.gpuSim], view, stream.instances, slots, stream.record);
	}

	// The same as instances of the renderer's meshes, one stream each; `farthest` is the greatest distance of a
	// vertex from its mesh's origin.
	export function writeGpuTargetMeshes(
		sys: ParticleSystem, eye: Vec3, forward: Vec3, up: Vec3, streams: Readonly<Span<MeshStream>>,
		planes: Vec<Vec4> = [], farthest: float32 = 0.0,
	): void {
		if (sys.gpuSim < 0) { return; }
		recordWaiting();
		const renderer: Borrow<RendererModule> = sys.asset.renderer;
		const rows = meshRows(renderer, sys.world, eye, forward, up);
		let order = gpuSimOrders[sys.gpuSim];
		let widest: float32 = 0.0;
		for (const mesh of streams) { widest = Math.max(widest, mesh.bounds.length()); }
		const reach: float32 = 2.0 * (farthest + renderer.pivot.length() * widest);
		const seen: Seen = planes.length == 0 ? everything() : { planes, reach: vec4f(reach, 0.0, 0.0, 0.0) };
		writeMeshesGpu(order, gpuSims[sys.gpuSim], drawViewOf(sys, eye, forward, seen), rows, streams);
		gpuSimOrders[sys.gpuSim] = order;
	}
} else when (webgl2 && !js) {
	import { FeedbackSim, destroy, slots, stepped, writeInstances } from "./feedbackSim";
	import { visualRows } from "./visual";
	import { contextGeneration } from "../gpu/door";

	struct Held {
		sim: FeedbackSim;
		curves: SimCurves;
		madeIn: int32;
		// Seconds since the system's last spawn.
		quiet: float32;
	}

	let held: Vec<Held> = [];
	let heldFree: Vec<int32> = [];

	export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }

	export function gpuTargetFor(sys: ParticleSystem): int32 {
		const curves = simCurves(sys.asset, sys.curves);
		if (!curves.ok) {
			console.log(`particles: the GPU target opened for an asset whose looks do not fit: ${curves.error}`);
			unreachable;
		}
		const one: Held = {
			sim: FeedbackSim.create(sys.capacity, curves.value, sys.spawned), curves: curves.value, madeIn: contextGeneration(),
			quiet: 0.0,
		};
		if (heldFree.length > 0) {
			const at: int32 = heldFree.pop() as int32;
			held[at] = one;
			return at;
		}
		held.push(one);
		return (held.length as int32) - 1;
	}

	export function closeGpuTarget(ref sys: ParticleSystem): void { freeGpuTarget(leaveGpuTarget(sys)); }

	export function leaveGpuTarget(ref sys: ParticleSystem): int32 {
		const at: int32 = sys.gpuSim;
		sys.gpuSim = -1;
		return at;
	}

	export function freeGpuTarget(at: int32): void {
		if (at < 0) { return; }
		if (held[at].madeIn == contextGeneration()) { held[at].sim.destroy(); }
		heldFree.push(at);
	}

	// A context loss takes the particles: the system goes on from none, as on compute.
	function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
		if (sys.gpuSim < 0) { return; }
		let one = held[sys.gpuSim];
		if (one.madeIn != contextGeneration()) {
			one.sim = FeedbackSim.create(sys.capacity, one.curves, sys.spawned);
			one.madeIn = contextGeneration();
		}
		const step = simStepOf(sys, h, one.curves, 0, 0);
		one.quiet = endOfStep(sys, h, one.quiet);
		let sim = one.sim;
		sim.stepped(step);
		one.sim = sim;
		held[sys.gpuSim] = one;
	}

	export function capturedSlots(sys: ParticleSystem): Vec<float32> { return held[sys.gpuSim].sim.slots(); }

	// Fills the instances of a stream of ParticleVisual, the sheet's frames laid over `tile`, or of Particle.
	export function writeCaptured(
		sys: ParticleSystem, visual: boolean, tile: Vec4f, cameraVelocity: Vec3, instances: uint32,
	): void {
		if (sys.gpuSim < 0) { return; }
		const one = held[sys.gpuSim];
		if (one.madeIn != contextGeneration()) { return; }
		const rows = visualRows(sys.asset, sys.world, one.curves.speedLooks.z == 1.0, tile, cameraVelocity);
		one.sim.writeInstances(rows, visual, instances);
	}
} else {
	export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }
	export function gpuTargetFor(sys: ParticleSystem): int32 {
		console.log("particles: the GPU target in a build with no compute backend");
		unreachable;
	}
	export function closeGpuTarget(ref sys: ParticleSystem): void {}
	export function leaveGpuTarget(ref sys: ParticleSystem): int32 { return -1; }
	export function freeGpuTarget(at: int32): void {}
	function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
		console.log("particles: the GPU target in a build with no compute backend");
		unreachable;
	}
}
