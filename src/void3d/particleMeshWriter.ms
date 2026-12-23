// Writes a Mesh-mode particle system as instances of its meshes (docs/PARTICLES-RENDER.md
// A.2.1): per particle the world-space 3x4 affine of its mesh, as three rows (row i = m_i0, m_i1,
// m_i2, t_i), then its colour, as runs of one mesh that are one draw each. The affine is
// composed here in Unity's left-handed frame, from the alignment axes, the particle's 3D
// rotation and size, the pivot and the flip, and crosses to Void's frame with z negated.

import { Vec3, vec3, identity, transformDirection } from "../math/math3d";
import { RenderMode, RendererModule, SimTarget, SimulationSpace } from "../particles/asset";
import { MeshPlace, MeshRows, meshOf, meshPlace, meshRows } from "../particles/meshBlock";
import {
	ParticleSystem, SIZE_X, SIZE_Y, SIZE_Z, ROT_X, ROT_Y, ROT_Z, COLOR_R, COLOR_G, COLOR_B, COLOR_A, MOVE_X, MOVE_Y, MOVE_Z,
} from "../particles/system";
import { vec3f } from "../shader/std";
import {
	DrawContext, InstanceRun, MeshId, StreamWriter, addStreamMesh, drawGpuStream, elementCount, gpuStreamBuffers, writeStream,
} from "./draw";
import { boundingRadius, isEmpty } from "./bounds";
import { Frustum3D } from "./frustum";
import { VertexLayout } from "./gpu3d";
import {
	ParticleWriter3D, ParticleWriteError, PARTICLE_MESH_INSTANCE_STRIDE, drawOrder, lentFloats, placed, planesOf, finite,
} from "./particleWriter";

// How instances of several meshes are ordered: grouped by mesh for a depth-tested material, where
// the order is invisible, or kept in draw order for a blended one, with a run per change of mesh.
export enum MeshDrawOrder {
	ByMesh,
	AsDrawn,
}

// `count` consecutive instances of mesh `mesh`, one instanced draw.
export struct MeshRun {
	mesh: int32;
	count: int32;
}

// The mesh a particle with `seed` draws.
export function meshIndexOf(renderer: RendererModule, seed: uint32): int32 {
	const zero: Vec3 = vec3(0.0, 0.0, 0.0);
	return meshOf(meshRows(renderer, identity(), zero, zero, zero), seed);
}

// Writes `sys`'s particles as mesh instances into `out` in `order`, and the runs that cover
// them, first to last, into `runs`: ByMesh gives a run per drawn mesh in mesh order, each in
// draw order; AsDrawn keeps the draw order. The camera is at `eye`, looking along `forward`
// with `up` (Void's frame). `boundsSizes` is each mesh's extent (max - min of its vertices), the
// unit of the pivot. Returns the run count.
export function writeMeshParticles(
	ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3, forward: Vec3, up: Vec3,
	boundsSizes: Readonly<Span<Vec3>>, order: MeshDrawOrder, out: Span<float32>,
	runs: Span<MeshRun>,
): Result<int32, ParticleWriteError> {
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	if (renderer.renderMode != RenderMode.Mesh) {
		return Result.err(ParticleWriteError.UnsupportedRenderMode);
	}
	const meshes: int32 = renderer.meshCount;
	if (meshes < 1 || (boundsSizes.length as int32) < meshes) {
		return Result.err(ParticleWriteError.ShortInstances);
	}
	const stride: int32 = PARTICLE_MESH_INSTANCE_STRIDE;
	const ordered = drawOrder(w, sys, eye, forward, stride, out.length as int32);
	if (!ordered.ok) { return Result.err(ordered.error); }
	const count: int32 = ordered.value;
	const cap: int32 = sys.stride;
	const rows: MeshRows = meshRows(renderer, sys.world, eye, forward, up);
	let counts: int32[4] = [0, 0, 0, 0];
	let runCount: int32 = 0;
	let last: int32 = -1;
	// w.scratch is free once the order is final: it holds each drawn slot's mesh index.
	for (let k = 0; k < count; k++) {
		const m: int32 = meshOf(rows, sys.seeds[w.order[k]]);
		w.scratch[k] = m;
		counts[m] = counts[m] + 1;
		if (order == MeshDrawOrder.AsDrawn && m != last) {
			if (runCount >= (runs.length as int32)) {
				return Result.err(ParticleWriteError.ShortInstances);
			}
			runs[runCount] = { mesh: m, count: 0 };
			runCount = runCount + 1;
			last = m;
		}
		if (order == MeshDrawOrder.AsDrawn) {
			runs[runCount - 1].count = runs[runCount - 1].count + 1;
		}
	}
	let starts: int32[4] = [0, 0, 0, 0];
	for (let m = 1; m < meshes; m++) { starts[m] = starts[m - 1] + counts[m - 1]; }
	if (order == MeshDrawOrder.ByMesh) {
		for (let m = 0; m < meshes; m++) {
			if (counts[m] == 0) { continue; }
			if (runCount >= (runs.length as int32)) {
				return Result.err(ParticleWriteError.ShortInstances);
			}
			runs[runCount] = { mesh: m, count: counts[m] };
			runCount = runCount + 1;
		}
	}
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	for (let k = 0; k < count; k++) {
		const i: int32 = w.order[k];
		const m: int32 = w.scratch[k];
		const p: Vec3 = placed(sys, i);
		const move: Vec3 = vec3(
			sys.data[MOVE_X * cap + i], sys.data[MOVE_Y * cap + i], sys.data[MOVE_Z * cap + i]);
		const velocity: Vec3 = local ? move.transformDirection(sys.world) : move;
		const place: MeshPlace = meshPlace(
			rows, vec3f(p.x, p.y, p.z), vec3f(velocity.x, velocity.y, velocity.z),
			vec3f(sys.data[ROT_X * cap + i], sys.data[ROT_Y * cap + i], sys.data[ROT_Z * cap + i]),
			vec3f(sys.data[SIZE_X * cap + i], sys.data[SIZE_Y * cap + i], sys.data[SIZE_Z * cap + i]),
			vec3f(boundsSizes[m].x, boundsSizes[m].y, boundsSizes[m].z), sys.seeds[i],
		);
		const slot: int32 = order == MeshDrawOrder.ByMesh ? starts[m] : k;
		const at: int32 = slot * stride;
		starts[m] = starts[m] + 1;
		out[at] = place.x.x;
		out[at + 1] = place.x.y;
		out[at + 2] = place.x.z;
		out[at + 3] = place.x.w;
		out[at + 4] = place.y.x;
		out[at + 5] = place.y.y;
		out[at + 6] = place.y.z;
		out[at + 7] = place.y.w;
		out[at + 8] = place.z.x;
		out[at + 9] = place.z.y;
		out[at + 10] = place.z.z;
		out[at + 11] = place.z.w;
		out[at + 12] = sys.data[COLOR_R * cap + i];
		out[at + 13] = sys.data[COLOR_G * cap + i];
		out[at + 14] = sys.data[COLOR_B * cap + i];
		out[at + 15] = sys.data[COLOR_A * cap + i];
		if (!finite(out[at..at + stride])) { return Result.err(ParticleWriteError.NonFinite); }
	}
	return Result.ok(runCount);
}

// The meshes a Mesh-mode system draws, renderer.meshCount of them, and the streams that hold its
// instances: one the CPU target fills for all, or one per mesh the GPU target's kernel fills.
export struct ParticleMeshes {
	meshes: Vec<MeshId>;
	streams: Vec<MeshId>;
}

export function addParticleMeshes(
	context: DrawContext, sys: ParticleSystem, meshes: Vec<MeshId>,
): Result<ParticleMeshes, ParticleWriteError> {
	if ((meshes.length as int32) != sys.asset.renderer.meshCount) { return Result.err(ParticleWriteError.MeshCount); }
	const gpu: boolean = sys.simTarget == SimTarget.Gpu;
	const wanted: int32 = gpu ? meshes.length as int32 : 1;
	let streams: Vec<MeshId> = [];
	for (let k = 0; k < wanted; k++) {
		const made = addStreamMesh(
			context, sys.capacity, VertexLayout.MeshInstances, gpu ? StreamWriter.Gpu : StreamWriter.Cpu,
		);
		if (!made.ok) { return Result.err(ParticleWriteError.StreamRefused); }
		streams.push(made.value);
	}
	return Result.ok({ meshes, streams });
}

// Writes this frame's particles of `sys` on whichever target runs it; run m, given to
// setMeshInstances, draws mesh m. `view` is writeParticleStream's.
export function writeParticleMeshes(
	context: DrawContext, drawn: ParticleMeshes, ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3, forward: Vec3,
	up: Vec3, view: Frustum3D | null = null,
): Result<Vec<InstanceRun>, ParticleWriteError> {
	if (sys.simTarget == SimTarget.Gpu) { return writeGpuMeshes(context, drawn, sys, eye, forward, up, view); }
	let sizes: Vec<Vec3> = [];
	for (const mesh of drawn.meshes) { sizes.push(extentOf(context, mesh)); }
	let runs: Vec<MeshRun> = new Array(drawn.meshes.length);
	let floats: Vec<float32> = lentFloats(w, sys.count * PARTICLE_MESH_INSTANCE_STRIDE);
	const wrote = writeMeshParticles(w, sys, eye, forward, up, sizes, MeshDrawOrder.ByMesh, floats, runs);
	let out: Vec<InstanceRun> = [];
	for (const _mesh of drawn.meshes) { out.push({ stream: drawn.streams[0], first: 0, count: 0 }); }
	let first: int32 = 0;
	for (let r = 0; wrote.ok && r < wrote.value; r++) {
		out[runs[r].mesh] = { stream: drawn.streams[0], first, count: runs[r].count };
		first = first + runs[r].count;
	}
	const sent: boolean = wrote.ok && writeStream(context, drawn.streams[0], floats, first).ok;
	w.floats = move floats;
	const _runs: int32 = try wrote;
	if (!sent) { return Result.err(ParticleWriteError.StreamRefused); }
	return Result.ok(out);
}

function extentOf(context: DrawContext, mesh: MeshId): Vec3 {
	const bounds = context.meshData[mesh.index].bounds;
	return bounds.isEmpty() ? vec3(0.0, 0.0, 0.0) : bounds.max - bounds.min;
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	import { MeshStream } from "../particles/gpuDraw";
	import { writeGpuTargetMeshes } from "../particles/system";

	function writeGpuMeshes(
		context: DrawContext, drawn: ParticleMeshes, sys: ParticleSystem, eye: Vec3, forward: Vec3, up: Vec3,
		view: Frustum3D | null,
	): Result<Vec<InstanceRun>, ParticleWriteError> {
		let streams: Vec<MeshStream> = [];
		let out: Vec<InstanceRun> = [];
		let farthest: float64 = 0.0;
		for (let m = 0; m < drawn.meshes.length; m++) {
			farthest = Math.max(farthest, context.meshData[drawn.meshes[m].index].bounds.boundingRadius());
			const buffers = gpuStreamBuffers(context, drawn.streams[m]);
			if (!buffers.ok) { return Result.err(ParticleWriteError.StreamRefused); }
			streams.push({
				bounds: extentOf(context, drawn.meshes[m]),
				indices: context.meshes[drawn.meshes[m].index].elementCount(),
				stream: { instances: buffers.value.instances, record: buffers.value.record },
			});
			if (!drawGpuStream(context, drawn.streams[m], true).ok) { return Result.err(ParticleWriteError.StreamRefused); }
			out.push({ stream: drawn.streams[m], first: 0, count: sys.capacity });
		}
		writeGpuTargetMeshes(sys, eye, forward, up, streams, planesOf(view), farthest as float32);
		return Result.ok(out);
	}
} else {
	function writeGpuMeshes(
		context: DrawContext, drawn: ParticleMeshes, sys: ParticleSystem, eye: Vec3, forward: Vec3, up: Vec3,
		view: Frustum3D | null,
	): Result<Vec<InstanceRun>, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}
}
