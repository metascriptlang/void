import { Vec4f, vec4f } from "../../shader/std";
import { AtlasTile } from "../billboard";
import { StreamError } from "../draw";

// Floats per instance of the Particle layout (position, size, rgba) and of ParticleVisual
// (position, width, height, anchor, rotation, uv rect, rgba, velocity, look, scale, pull and the
// emitter's right and up). The render mode is the same for every particle of a system; it rides
// each instance because a material's one uniform block is the fragment stage's, and the vertex
// stage has no block of its own to read it from (docs/PARTICLES-RENDER.md A.2).
export const PARTICLE_INSTANCE_STRIDE: int32 = 8;
export const PARTICLE_VISUAL_INSTANCE_STRIDE: int32 = 36;
// The first of them, a particle's own; the rest are the same for every particle of a system.
export const OWN_FLOATS: int32 = 19;
// A mesh instance: three rows of the world-space 3x4 affine, then rgba (particleMeshWriter.ms).
export const PARTICLE_MESH_INSTANCE_STRIDE: int32 = 16;

export enum ParticleWriteError {
	ShortInstances,
	// The frames do not cover the texture sheet: one tile per sheet frame, or one without a sheet.
	FrameCount,
	// The renderer asks for a mode the program does not draw: Mesh, or anything but a view
	// billboard for the point program.
	UnsupportedRenderMode,
	NonFinite,
	// writeParticles or writeParticlePoints on a system the GPU target runs: its particles are on
	// the GPU; writeParticleStream draws them.
	GpuTarget,
	// The draw stream refused the write (draw.ms StreamError).
	StreamRefused,
	// addParticleMeshes with another number of meshes than renderer.meshCount.
	MeshCount,
}

// What a draw stream answered, as the writer answers it.
export function streamed<T>(answer: Result<T, StreamError>): Result<T, ParticleWriteError> {
	if (!answer.ok) { return Result.err(ParticleWriteError.StreamRefused); }
	return Result.ok(answer.value);
}

export function uvRect(this t: AtlasTile): Vec4f { return vec4f(t.u, t.v, t.u2, t.v2); }

// A number less itself is zero unless it is infinite or no number.
export function finite(row: Readonly<Span<float32>>): boolean {
	let bad: int32 = 0;
	for (let c = 0; c < row.length; c++) { bad = bad | (row[c] - row[c] != 0.0 ? 1 : 0); }
	return bad == 0;
}
