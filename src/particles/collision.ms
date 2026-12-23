// What the simulation meets and is pushed by (docs/PARTICLES-SIM.md §3, §5.5), packed from the
// asset and what the app placed into the rows collisionBlock.ms and fieldBlock.ms read, and the CPU
// target's loops over them. The CPU target takes any number of surfaces and fields, the GPU's
// tables a fixed one.

export {
	MAX_GPU_TRIGGER_COLLIDERS, surfaceRows, colliderRows, sweep, overlaps, sdfSide, colliderTable,
} from "./collision/surfaces";
export {
	forceFieldRows, vectorFieldRows, sdfRows, conformSphere, spherePull, sdfPull, fieldTable,
} from "./collision/fields";
export {
	readsDistanceField, volumesPlaced, sampleVolume, sweepSdf, sdfTexels, volumeWords,
} from "./collision/volumes";
export { depthRows, cpuSimGap } from "./collision/depth";
