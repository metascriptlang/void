import { vec3, identity } from "../../math/math3d";
import { ParticleSystemAsset, SimTarget, noVolume } from "../asset";
import { SimTargetError, autoGpu, chooseSimTarget, deviceSimulates, gpuSimGap } from "../simTarget";
import { unitDraw } from "../curve";
import { compileCurves } from "../compiled";
import { cpuSimGap } from "../collision";
import { noSceneDepth } from "../sceneDepth";
import { TrailRings } from "../trailRing";
import { PARTICLE_COLUMNS, columnStride } from "../columns";
import { ParticleSystemError, validateAsset } from "./validate";
import { ParticleSystem, DEFAULT_STEP } from "./state";
import { DRAW_NOISE_OFFSET } from "./draws";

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
