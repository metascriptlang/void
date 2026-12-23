import { Mat4, position } from "../../math/math3d";
import { ParticleSystemAsset, SimTarget } from "../asset";
import { unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import { volumesPlaced } from "../collision";
import { TrailRings, recordsTrails, ringPoints } from "../trailRing";
import { ParticleSystemError } from "./validate";
import { FrameSteps, ParticleSystem } from "./state";
import { DRAW_START_DELAY } from "./draws";
import { prewarmSteps, frameSteps, beginFrame, enterStep, trailStep } from "./clock";
import { lacksMesh } from "./placed";
import { advanceEmitter } from "./emission";
import { updateParticles } from "./motion";
import { runModules } from "./modules";
import { openGpuTarget, closeGpuTarget, stepGpuTarget } from "./gpuTarget";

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
