import { Vec3 } from "../../math/math3d";
import { SimTarget } from "../../particles/asset";
import { DrawContext, MeshId, reserveStream, writeStream } from "../draw";
import { VertexLayout } from "../gpu3d";
import { TrailChains, TrailVertex, buildTrails } from "../../particles/trail";
import { TrailEnd, TrailQuad, trailQuad } from "../../particles/trailBlock";
import { ParticleSystem } from "../../particles/system";
import { vec3f, vec4f } from "../../shader/std";
import { AtlasTile } from "../billboard";
import { writeGpuTrails } from "./gpuStream";
import { PARTICLE_VISUAL_INSTANCE_STRIDE, ParticleWriteError, finite } from "./instance";
import { WHOLE_TEXTURE, addParticleStream } from "./stream";

function trailEnd(v: TrailVertex): TrailEnd {
	return {
		place: vec3f(v.position.x, v.position.y, v.position.z), width: v.width,
		color: vec4f(v.color.r, v.color.g, v.color.b, v.color.a), u: v.u,
	};
}

// Writes `chains` as one quad per segment, seen through a camera whose view plane is spanned by
// `right` and `up`: each quad spans its segment's projection on that plane, as wide as the trail,
// with u along the trail and v across it on `t`. Returns the instance count.
export function writeTrails(
	chains: TrailChains, t: AtlasTile, right: Vec3, up: Vec3, out: Span<float32>,
): Result<int32, ParticleWriteError> {
	const stride: int32 = PARTICLE_VISUAL_INSTANCE_STRIDE;
	const segments: int32 = (chains.vertices.length as int32) - chains.chainCount();
	if (segments > 2147483647 / stride || (out.length as int32) < segments * stride) {
		return Result.err(ParticleWriteError.ShortInstances);
	}
	const tile = vec4f(t.u, t.v, t.u2, t.v2);
	let n: int32 = 0;
	for (let c = 0; c < chains.chainCount(); c++) {
		const end: int32 = chains.chainEnd(c);
		for (let v = chains.starts[c]; v + 1 < end; v++) {
			const a: TrailVertex = chains.vertices[v];
			const b: TrailVertex = chains.vertices[v + 1];
			const q: TrailQuad = trailQuad(
				trailEnd(a), trailEnd(b), vec3f(right.x, right.y, right.z), vec3f(up.x, up.y, up.z), tile,
			);
			const at: int32 = n * stride;
			out[at] = q.middle.x;
			out[at + 1] = q.middle.y;
			out[at + 2] = q.middle.z;
			out[at + 3] = q.length;
			out[at + 4] = q.width;
			out[at + 5] = 0.0;
			out[at + 6] = 0.0;
			out[at + 7] = q.turn;
			out[at + 8] = q.uv.x;
			out[at + 9] = q.uv.y;
			out[at + 10] = q.uv.z;
			out[at + 11] = q.uv.w;
			out[at + 12] = q.color.x;
			out[at + 13] = q.color.y;
			out[at + 14] = q.color.z;
			out[at + 15] = q.color.w;
			for (let z = 16; z < stride; z++) { out[at + z] = 0.0; }
			if (!finite(out[at..at + stride])) { return Result.err(ParticleWriteError.NonFinite); }
			n = n + 1;
		}
	}
	return Result.ok(n);
}

// The draw stream of a system's trails, a ParticleVisual quad per segment, and what the CPU target
// builds them in.
export struct TrailStream {
	mesh: MeshId;
	chains: TrailChains;
	floats: Vec<float32>;
}

export function addTrailStream(context: DrawContext, sys: ParticleSystem): Result<TrailStream, ParticleWriteError> {
	const made = addParticleStream(context, sys, VertexLayout.ParticleVisual);
	if (!made.ok) { return Result.err(made.error); }
	return Result.ok({ mesh: made.value, chains: TrailChains.create(), floats: [] });
}

// Draws this frame's trails of `sys` into `trails.mesh` on whichever target runs it, seen through a
// camera whose view plane `right` and `up` span; the stream grows to the segments they need. Answers
// how many it may draw: the segments on the CPU target, room for them on the GPU's.
export function writeTrailStream(
	context: DrawContext, ref trails: TrailStream, sys: ParticleSystem, right: Vec3, up: Vec3,
	tile: AtlasTile = WHOLE_TEXTURE,
): Result<int32, ParticleWriteError> {
	if (sys.simTarget == SimTarget.Gpu) { return writeGpuTrails(context, trails.mesh, sys, right, up, tile); }
	buildTrails(sys, trails.chains);
	const segments: int32 = (trails.chains.vertices.length as int32) - trails.chains.chainCount();
	while ((trails.floats.length as int32) < segments * PARTICLE_VISUAL_INSTANCE_STRIDE) { trails.floats.push(0.0); }
	const written: int32 = try writeTrails(trails.chains, tile, right, up, trails.floats);
	if (written > 0 && !reserveStream(context, trails.mesh, written).ok) {
		return Result.err(ParticleWriteError.StreamRefused);
	}
	if (!writeStream(context, trails.mesh, trails.floats, written).ok) {
		return Result.err(ParticleWriteError.StreamRefused);
	}
	return Result.ok(written);
}
