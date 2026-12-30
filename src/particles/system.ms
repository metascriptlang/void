// One Unity particle system at runtime (docs/PARTICLES-SIM.md §1, §5, §6): the authored asset,
// its curves compiled once, and the live particles as columns. Time advances in fixed steps with
// a remainder, every random value is a hash of the particle's seed, so a system's columns are a
// pure function of its asset, seed and per-update inputs at any frame rate.

export {
	StepClock, FrameSteps, TriggerEvent, ParticleEvent, BirthLink, ParticleSystem, column, isAlive,
} from "./system/state";
export { MAX_TRIGGER_COLLIDERS, ParticleSystemError } from "./system/validate";
export { create } from "./system/create";
export { prewarmSteps, frameSteps, beginFrame, trailStep } from "./system/clock";
export { placeSpawnMesh } from "./system/placed";
export { spawnFromEvent } from "./system/spawn";
export { eventOf } from "./system/events";
export { hasTrail, trailSeconds } from "./system/trails";
export { moduleParticle, moduleInput, keepModule, recordModuleTrails } from "./system/modules";
export {
	playSystem, startPlaying, stopSystem, stopOnCpu, stepWithin, updateSystem, stepBy,
} from "./system/play";
export { DRAW_LIGHT } from "./system/draws";
export {
	openGpuTarget, gpuTargetFor, closeGpuTarget, leaveGpuTarget, freeGpuTarget,
} from "./system/gpuTarget";
when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || voidCpu || raiser)) {
	export { recordWaiting } from "./system/computeTurns";
	export { GpuStep, runGpuStep, advanceForGpu, emitWithinGpu } from "./system/computeStep";
	export {
		gpuTargetOf, writeGpuTargetPoints, writeGpuTargetVisuals, gpuTrailSegments,
		writeGpuTargetTrails, writeGpuTargetMeshes,
	} from "./system/computeDraws";
} else when (webgl2 && !js) {
	export { capturedSlots, writeCaptured } from "./system/captureTarget";
}
export { DRAW_FLIP_U, DRAW_FLIP_V, DRAW_SUB_EMITTER } from "./simBlocks";
export { DRAW_FLIP_Z, DRAW_MESH } from "./meshBlock";
export { mix } from "./curve";
export {
	POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME, START_SIZE_X,
	START_SIZE_Y, START_SIZE_Z, SIZE_X, SIZE_Y, SIZE_Z, ROT_X, ROT_Y, ROT_Z, START_R, START_G,
	START_B, START_A, COLOR_R, COLOR_G, COLOR_B, COLOR_A, FRAME, CUSTOM1_X, CUSTOM2_X, PENDING,
	BIRTH_CARRY, MAX_BIRTH_LINKS, RIBBON, PARTICLE_COLUMNS, columnStride,
} from "./columns";
