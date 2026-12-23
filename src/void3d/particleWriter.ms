// Writes a particle system's live particles as Program.ParticleVisual instances, in the order its
// renderer sorts them (docs/PARTICLES.md, tier T0's CPU writer; the layout is vertexLayouts.ms's
// ParticleVisual: position, width, height, anchor, clockwise rotation, uv rect, colour, world
// velocity, then the system's render mode, which shader3d.ms particleVisualPoint reads).
// Trails write the same instances, one view-facing quad per trail segment.

export {
	PARTICLE_INSTANCE_STRIDE, PARTICLE_MESH_INSTANCE_STRIDE, PARTICLE_VISUAL_INSTANCE_STRIDE,
	ParticleWriteError, finite,
} from "./particleWriter/instance";
export { ParticleWriter3D, create, drawOrder, lentFloats } from "./particleWriter/order";
export {
	placed, sheetTiles, writeParticlePoints, writeParticles,
} from "./particleWriter/particles";
export {
	TrailStream, addTrailStream, writeTrailStream, writeTrails,
} from "./particleWriter/trails";
export { addParticleStream, writeParticleStream } from "./particleWriter/stream";
export { planesOf } from "./particleWriter/gpuStream";
