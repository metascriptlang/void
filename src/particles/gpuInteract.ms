// The GPU target's update for a system that collides, triggers or is pushed by fields: gpuExecutor.ms's
// own with what T0 runs between its forces and its limits, and after the move (system.ms
// updateParticles, in its order), over the tables of collision.ms and the textures the app placed. A
// system that has none of it keeps the smaller kernel.

export { simInteractCs } from "./gpuInteract/kernel";
export { GpuVolume, waitingVolume } from "./gpuInteract/volume";
export {
	GpuInteraction, create, freeInteraction, gather, inTable, placePatches, updateOf,
} from "./gpuInteract/interaction";
