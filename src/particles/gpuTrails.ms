// The Trails module on the GPU target (ledger ~/metascript/.wt/traces/void-particles/trails.md):
// trailRing.ms's ring of points per particle, recorded after each step, and trail.ms's chains
// written as the Program.ParticleVisual quads particleWriter.ms writeTrails makes, through the
// formulas of trailBlock.ms. PerParticle trails keep fixed rings, as Unity's strips own a fixed
// range of slots (VFXDataParticle.cs:316 @09e812d); Ribbon chains link the live particles.
//
// A particle owns the ring that holds its seed. When trails outlive their particles each slot has
// several rings and a newborn takes the next in turn, enough that the one it takes has drained.

export {
	QuadRow, RING_LIVE, RING_ORPHAN, RibbonLink, RibbonTotal, TrailBindings, TrailInput,
	TrailParams, TrailRing,
} from "./gpuTrails/bindings";
export { trailRecordCs } from "./gpuTrails/record";
export { trailBeginCs, trailWriteCs } from "./gpuTrails/segments";
export { ribbonWalkCs, ribbonWriteCs } from "./gpuTrails/ribbons";
export {
	GpuTrails, RING_WORDS, create, destroy, drawRecord, isRibbon, pointsBuffer, remade, ringsBuffer,
	segmentCapacity,
} from "./gpuTrails/state";
export { TrailView, recordTrailsGpu, writeTrailsGpu } from "./gpuTrails/dispatch";
