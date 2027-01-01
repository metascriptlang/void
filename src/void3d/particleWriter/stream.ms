import { registerStockRows } from "../stockRows";
import { Vec3, vec3 } from "../../math/math3d";
import { SimTarget, TextureSheetAnimationModule } from "../../particles/asset";
import {
	DrawContext, MeshId, StreamWriter, addStreamMesh, streamLayout, writeStream,
} from "../draw";
import { VertexLayout } from "../gpu3d";
import { ParticleSystem } from "../../particles/system";
import { AtlasTile } from "../billboard";
import { Frustum3D } from "../frustum";
import { writeGpuStream } from "./gpuStream";
import {
	PARTICLE_INSTANCE_STRIDE, PARTICLE_VISUAL_INSTANCE_STRIDE, ParticleWriteError,
	streamed,
} from "./instance";
import { ParticleWriter3D, lentFloats } from "./order";
import { sheetTiles, shown, writeParticlePoints, writeParticles } from "./particles";

// The draw stream `sys` is drawn from: one the CPU writes, or one the GPU target's kernel writes
// when simTarget chose the GPU. `layout` is the material's program's, Particle or ParticleVisual,
// which adds height, rotation, sheet frames and the renderer's modes.
export function addParticleStream(
	context: DrawContext, sys: ParticleSystem, layout: VertexLayout = VertexLayout.Particle,
): Result<MeshId, ParticleWriteError> {
	registerStockRows(["particle", "particleCutout"]);
	const writer = sys.simTarget == SimTarget.Gpu ? StreamWriter.Gpu : StreamWriter.Cpu;
	return streamed(addStreamMesh(context, sys.capacity, layout, writer));
}

export const WHOLE_TEXTURE: AtlasTile = { u: 0.0, v: 0.0, u2: 1.0, v2: 1.0 };

// Draws this frame's particles of `sys` into `mesh` (addParticleStream) on whichever target runs
// it: the CPU target writes them through `w` (writeParticles or writeParticlePoints, by the
// stream's layout), the GPU target's kernels sort and write them and set how many are drawn, so the
// count this returns is the capacity there. A ParticleVisual stream lays the texture sheet's frames
// over `tile` and reads `cameraVelocity` for a stretch. Given the camera's `view`, a compute pass
// leaves out the particles it does not show, which pays in a large system that surrounds the
// camera; the picture is the same without it, and on the targets that have no such pass.
export function writeParticleStream(
	context: DrawContext, mesh: MeshId, ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3,
	forward: Vec3, tile: AtlasTile = WHOLE_TEXTURE,
	cameraVelocity: Vec3 = vec3(0.0, 0.0, 0.0), view: Frustum3D | null = null,
): Result<int32, ParticleWriteError> {
	const visual: boolean = streamLayout(context, mesh) == VertexLayout.ParticleVisual;
	if (sys.simTarget == SimTarget.Gpu) {
		const visible: boolean = try shown(sys, visual);
		return writeGpuStream(
			context, mesh, sys, visual, visible, eye, forward, tile, cameraVelocity, view,
		);
	}
	let floats: Vec<float32> = lentFloats(
		w, sys.count * (visual ? PARTICLE_VISUAL_INSTANCE_STRIDE : PARTICLE_INSTANCE_STRIDE),
	);
	const sheet: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const wrote: Result<int32, ParticleWriteError> = visual ?
		writeParticles(
			w, sys, sheet.enabled ? sheetTiles(tile, sheet.numTilesX, sheet.numTilesY) : [tile],
			eye, forward, cameraVelocity, floats,
		) :
		writeParticlePoints(w, sys, eye, forward, floats);
	const sent: boolean = wrote.ok && writeStream(context, mesh, floats, wrote.value).ok;
	w.floats = move floats;
	const written: int32 = try wrote;
	if (!sent) { return Result.err(ParticleWriteError.StreamRefused); }
	return Result.ok(written);
}
