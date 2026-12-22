// Writes a particle system's live particles as Program.ParticleVisual instances, in the order its
// renderer sorts them (docs/PARTICLES.md, tier T0's CPU writer; the layout is vertexLayouts.ms's
// ParticleVisual: position, width, height, anchor, clockwise rotation, uv rect, colour, world
// velocity, then the system's render mode, which shader3d.ms particleVisualPoint reads).
// Trails write the same instances, one view-facing quad per trail segment.

import { Vec3, vec3, transformDirection } from "../math/math3d";
import {
	ParticleSortMode, RenderMode, RenderAlignment, SimulationSpace, RendererModule,
	TextureSheetAnimationModule, SimTarget,
} from "../particles/asset";
import {
	DrawContext, MeshId, StreamWriter, addStreamMesh, drawGpuStream, gpuStreamBuffers, reserveStream, streamLayout, writeStream,
} from "./draw";
import { VertexLayout } from "./gpu3d";
import { unitDraw } from "../particles/curve";
import { TrailChains, TrailVertex, buildTrails } from "../particles/trail";
import { TrailEnd, TrailQuad, trailQuad } from "../particles/trailBlock";
import {
	ParticleSystem, POS_X, POS_Y, POS_Z, ROT_Z, SIZE_X, SIZE_Y, COLOR_R, COLOR_G, COLOR_B,
	COLOR_A, FRAME, AGE, DRAW_FLIP_U, DRAW_FLIP_V, MOVE_X, MOVE_Y, MOVE_Z,
} from "../particles/system";
import { VisualRows, visualRows } from "../particles/visual";
import { vec3f, vec4f } from "../shader/std";
import { AtlasTile } from "./billboard";
import { sortKeyOf } from "./sortKey";

// Floats per instance of the Particle layout (position, size, rgba) and of ParticleVisual
// (position, width, height, anchor, rotation, uv rect, rgba, velocity, look, scale, pull and the
// emitter's right and up). The render mode is the same for every particle of a system; it rides
// each instance because a material's one uniform block is the fragment stage's, and the vertex
// stage has no block of its own to read it from (docs/PARTICLES-RENDER.md A.2).
export const PARTICLE_INSTANCE_STRIDE: int32 = 8;
export const PARTICLE_VISUAL_INSTANCE_STRIDE: int32 = 36;
// A mesh instance: three rows of the world-space 3x4 affine, then rgba (particleMeshWriter.ms).
export const PARTICLE_MESH_INSTANCE_STRIDE: int32 = 16;

const RADIX_BITS: int32 = 11;
const RADIX_BUCKETS: int32 = 2048;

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

// Scratch for the sort and for a stream's instances, kept across frames so writing allocates only when
// the count grows.
export struct ParticleWriter3D {
	order: Vec<int32>;
	keys: Vec<float32>;
	scratch: Vec<int32>;
	bits: Vec<uint32>;
	bitsScratch: Vec<uint32>;
	buckets: Vec<int32>;
	floats: Vec<float32>;
}

export function create(this typeof ParticleWriter3D): ParticleWriter3D {
	return { order: [], keys: [], scratch: [], bits: [], bitsScratch: [], buckets: [], floats: [] };
}

// `w`'s instance floats, `count` of them at least, to be put back when they are written.
export function lentFloats(ref w: ParticleWriter3D, count: int32): Vec<float32> {
	let floats: Vec<float32> = move w.floats;
	if ((floats.length as int32) < count) { floats.length = count; }
	return floats;
}

// The frames of a texture sheet laid over `t`, left to right then top to bottom.
export function sheetTiles(t: AtlasTile, across: int32, down: int32): Vec<AtlasTile> {
	const du: float32 = (t.u2 - t.u) / (across as float32);
	const dv: float32 = (t.v2 - t.v) / (down as float32);
	let out: Vec<AtlasTile> = [];
	for (let row = 0; row < down; row++) {
		for (let col = 0; col < across; col++) {
			out.push({
				u: t.u + du * (col as float32), v: t.v + dv * (row as float32),
				u2: t.u + du * ((col + 1) as float32), v2: t.v + dv * ((row + 1) as float32),
			});
		}
	}
	return out;
}

function grow(ref w: ParticleWriter3D, count: int32): void {
	while ((w.order.length as int32) < count) {
		w.order.push(0);
		w.keys.push(0.0);
		w.scratch.push(0);
		w.bits.push(0);
		w.bitsScratch.push(0);
	}
	while ((w.buckets.length as int32) < RADIX_BUCKETS) { w.buckets.push(0); }
}

// One radix pass: `fromKeys`/`fromSlots` scattered stably by the digit at `shift` into
// `toKeys`/`toSlots`.
function scatter(
	fromKeys: Span<uint32>, fromSlots: Span<int32>, toKeys: Span<uint32>, toSlots: Span<int32>,
	buckets: Span<int32>, count: int32, shift: uint32,
): void {
	for (let d = 0; d < RADIX_BUCKETS; d++) { buckets[d] = 0; }
	for (let i = 0; i < count; i++) {
		const d: int32 = ((fromKeys[i] >> shift) & 2047) as int32;
		buckets[d] = buckets[d] + 1;
	}
	let start: int32 = 0;
	for (let d = 0; d < RADIX_BUCKETS; d++) {
		const n: int32 = buckets[d];
		buckets[d] = start;
		start = start + n;
	}
	for (let i = 0; i < count; i++) {
		const key: uint32 = fromKeys[i];
		const d: int32 = ((key >> shift) & 2047) as int32;
		const at: int32 = buckets[d];
		buckets[d] = at + 1;
		toKeys[at] = key;
		toSlots[at] = fromSlots[i];
	}
}

// Sorts `order[0, count)`, slot i keyed by `keys[i]`, ascending and stable: an LSD radix sort
// of the keys' bits in 11-bit digits (docs/PARTICLES-RUNTIME.md §3, sorting).
function sortOrder(ref w: ParticleWriter3D, count: int32): void {
	for (let i = 0; i < count; i++) { w.bits[i] = sortKeyOf(w.keys[w.order[i]]); }
	scatter(w.bits, w.order, w.bitsScratch, w.scratch, w.buckets, count, 0);
	scatter(w.bitsScratch, w.scratch, w.bits, w.order, w.buckets, count, RADIX_BITS as uint32);
	scatter(
		w.bits, w.order, w.bitsScratch, w.scratch, w.buckets, count, (2 * RADIX_BITS) as uint32,
	);
	for (let i = 0; i < count; i++) { w.order[i] = w.scratch[i]; }
}

export function placed(sys: ParticleSystem, i: int32): Vec3 {
	const cap: int32 = sys.stride;
	const p: Vec3 = vec3(
		sys.data[POS_X * cap + i], sys.data[POS_Y * cap + i], sys.data[POS_Z * cap + i],
	);
	return sys.asset.main.simulationSpace == SimulationSpace.Local ? p * sys.world : p;
}

// Whether `sys` draws at all: false for RenderMode.None, an error for Mesh, and for the point
// program (`visual` false) for anything but a view billboard, which a point cannot orient.
function drawn(sys: ParticleSystem, visual: boolean): Result<boolean, ParticleWriteError> {
	if (sys.simTarget == SimTarget.Gpu) { return Result.err(ParticleWriteError.GpuTarget); }
	return shown(sys, visual);
}

function shown(sys: ParticleSystem, visual: boolean): Result<boolean, ParticleWriteError> {
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	if (renderer.renderMode == RenderMode.None) { return Result.ok(false); }
	if (renderer.renderMode == RenderMode.Mesh) {
		return Result.err(ParticleWriteError.UnsupportedRenderMode);
	}
	if (!visual
		&& (renderer.renderMode != RenderMode.Billboard
			|| renderer.alignment != RenderAlignment.View)) {
		return Result.err(ParticleWriteError.UnsupportedRenderMode);
	}
	return Result.ok(true);
}

// Puts `w.order[0, count)` in the order `sys`'s renderer draws its particles, seen from `eye`
// looking along `forward`, and refuses an `out` too short for `count` instances of `stride`.
export function drawOrder(
	ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3, forward: Vec3, stride: int32,
	outLength: int32,
): Result<int32, ParticleWriteError> {
	const count: int32 = sys.count;
	if (count > 2147483647 / stride || outLength < count * stride) {
		return Result.err(ParticleWriteError.ShortInstances);
	}
	grow(w, count);
	const cap: int32 = sys.stride;
	for (let i = 0; i < count; i++) { w.order[i] = i; }
	// Keys sort ascending, so whatever is drawn first gets the smallest key.
	const mode: ParticleSortMode = sys.asset.renderer.sortMode;
	if (mode != ParticleSortMode.None) {
		for (let i = 0; i < count; i++) {
			const p: Vec3 = placed(sys, i);
			const age: float32 = sys.data[AGE * cap + i];
			w.keys[i] = match (mode) {
				ParticleSortMode.None => 0.0,
				ParticleSortMode.Distance => -(p - eye).length(),
				ParticleSortMode.DistanceReverse => (p - eye).length(),
				ParticleSortMode.Depth => -(p - eye).dot(forward),
				ParticleSortMode.DepthReverse => (p - eye).dot(forward),
				ParticleSortMode.OldestInFront => age,
				ParticleSortMode.YoungestInFront => -age,
			};
		}
		sortOrder(w, count);
	}
	return Result.ok(count);
}

export function finite(out: Span<float32>, at: int32, stride: int32): boolean {
	for (let c = 0; c < stride; c++) {
		if (!Number.isFinite(out[at + c])) { return false; }
	}
	return true;
}

// Writes `sys`'s particles into `out`, drawn first to last, seen from `eye` looking along
// `forward` and moving at `cameraVelocity` (read by cameraVelocityScale). `frames` holds one tile
// per sheet frame. Returns the instance count.
export function writeParticles(
	ref w: ParticleWriter3D, sys: ParticleSystem, frames: Readonly<Span<AtlasTile>>, eye: Vec3,
	forward: Vec3, cameraVelocity: Vec3, out: Span<float32>,
): Result<int32, ParticleWriteError> {
	const visible = drawn(sys, true);
	if (!visible.ok) { return Result.err(visible.error); }
	if (!visible.value) { return Result.ok(0); }
	const sheet: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const wanted: int32 = sheet.enabled ? sheet.numTilesX * sheet.numTilesY : 1;
	if ((frames.length as int32) != wanted) { return Result.err(ParticleWriteError.FrameCount); }
	const stride: int32 = PARTICLE_VISUAL_INSTANCE_STRIDE;
	const ordered = drawOrder(w, sys, eye, forward, stride, out.length as int32);
	if (!ordered.ok) { return Result.err(ordered.error); }
	const count: int32 = ordered.value;
	const cap: int32 = sys.stride;
	const last: int32 = wanted - 1;
	const rows: VisualRows = visualRows(sys.asset, sys.world, true, vec4f(0.0, 0.0, 1.0, 1.0), cameraVelocity);
	for (let k = 0; k < count; k++) {
		const i: int32 = w.order[k];
		const p: Vec3 = placed(sys, i);
		let frame: int32 = sheet.enabled ? sys.data[FRAME * cap + i] as int32 : 0;
		if (frame > last) { frame = last; }
		const t: AtlasTile = frames[frame];
		const seed: uint32 = sys.seeds[i];
		const mirrorU: boolean = unitDraw(seed, DRAW_FLIP_U) < rows.shape.z;
		const mirrorV: boolean = unitDraw(seed, DRAW_FLIP_V) < rows.shape.w;
		const at: int32 = k * stride;
		out[at] = p.x;
		out[at + 1] = p.y;
		out[at + 2] = p.z;
		out[at + 3] = sys.data[SIZE_X * cap + i];
		out[at + 4] = sys.data[SIZE_Y * cap + i];
		out[at + 5] = rows.anchor.x;
		out[at + 6] = rows.anchor.y;
		out[at + 7] = sys.data[ROT_Z * cap + i];
		out[at + 8] = mirrorU ? t.u2 : t.u;
		out[at + 9] = mirrorV ? t.v2 : t.v;
		out[at + 10] = mirrorU ? t.u : t.u2;
		out[at + 11] = mirrorV ? t.v : t.v2;
		out[at + 12] = sys.data[COLOR_R * cap + i];
		out[at + 13] = sys.data[COLOR_G * cap + i];
		out[at + 14] = sys.data[COLOR_B * cap + i];
		out[at + 15] = sys.data[COLOR_A * cap + i];
		const move: Vec3 = vec3(
			sys.data[MOVE_X * cap + i], sys.data[MOVE_Y * cap + i], sys.data[MOVE_Z * cap + i]);
		const world: Vec3 = sys.asset.main.simulationSpace == SimulationSpace.Local ?
			move.transformDirection(sys.world) : move;
		out[at + 16] = world.x;
		out[at + 17] = world.y;
		out[at + 18] = world.z;
		out[at + 19] = rows.look.x;
		out[at + 20] = rows.look.y;
		out[at + 21] = rows.look.z;
		out[at + 22] = rows.look.w;
		out[at + 23] = rows.scale.x;
		out[at + 24] = rows.scale.y;
		out[at + 25] = rows.scale.z;
		out[at + 26] = rows.scale.w;
		out[at + 27] = rows.pull.x;
		out[at + 28] = rows.pull.y;
		out[at + 29] = rows.pull.z;
		out[at + 30] = rows.right.x;
		out[at + 31] = rows.right.y;
		out[at + 32] = rows.right.z;
		out[at + 33] = rows.up.x;
		out[at + 34] = rows.up.y;
		out[at + 35] = rows.up.z;
		if (!finite(out, at, stride)) { return Result.err(ParticleWriteError.NonFinite); }
	}
	return Result.ok(count);
}

// The same particles in the same order as `writeParticles`, as Program.Particle instances:
// position, width and colour, with no uv, height, anchor or rotation.
export function writeParticlePoints(
	ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3, forward: Vec3, out: Span<float32>,
): Result<int32, ParticleWriteError> {
	const visible = drawn(sys, false);
	if (!visible.ok) { return Result.err(visible.error); }
	if (!visible.value) { return Result.ok(0); }
	const stride: int32 = PARTICLE_INSTANCE_STRIDE;
	const ordered = drawOrder(w, sys, eye, forward, stride, out.length as int32);
	if (!ordered.ok) { return Result.err(ordered.error); }
	const count: int32 = ordered.value;
	const cap: int32 = sys.stride;
	for (let k = 0; k < count; k++) {
		const i: int32 = w.order[k];
		const p: Vec3 = placed(sys, i);
		const at: int32 = k * stride;
		out[at] = p.x;
		out[at + 1] = p.y;
		out[at + 2] = p.z;
		out[at + 3] = sys.data[SIZE_X * cap + i];
		out[at + 4] = sys.data[COLOR_R * cap + i];
		out[at + 5] = sys.data[COLOR_G * cap + i];
		out[at + 6] = sys.data[COLOR_B * cap + i];
		out[at + 7] = sys.data[COLOR_A * cap + i];
		if (!finite(out, at, stride)) { return Result.err(ParticleWriteError.NonFinite); }
	}
	return Result.ok(count);
}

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
			for (let k = 0; k < stride; k++) {
				if (!Number.isFinite(out[at + k])) {
					return Result.err(ParticleWriteError.NonFinite);
				}
			}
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

// The draw stream `sys` is drawn from: one the CPU writes, or one the GPU target's kernel writes when
// simTarget chose the GPU. `layout` is the material's program's, Particle or ParticleVisual, which
// adds height, rotation, sheet frames and the renderer's modes.
export function addParticleStream(
	context: DrawContext, sys: ParticleSystem, layout: VertexLayout = VertexLayout.Particle,
): Result<MeshId, ParticleWriteError> {
	const writer = sys.simTarget == SimTarget.Gpu ? StreamWriter.Gpu : StreamWriter.Cpu;
	const made = addStreamMesh(context, sys.capacity, layout, writer);
	if (!made.ok) { return Result.err(ParticleWriteError.StreamRefused); }
	return Result.ok(made.value);
}

const WHOLE_TEXTURE: AtlasTile = { u: 0.0, v: 0.0, u2: 1.0, v2: 1.0 };

// Draws this frame's particles of `sys` into `mesh` (addParticleStream) on whichever target runs it:
// the CPU target writes them through `w` (writeParticles or writeParticlePoints, by the stream's
// layout), the GPU target's kernels sort and write them and set how many are drawn, so the
// count this returns is the capacity there. A ParticleVisual
// stream lays the texture sheet's frames over `tile` and reads `cameraVelocity` for a stretch.
export function writeParticleStream(
	context: DrawContext, mesh: MeshId, ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3,
	forward: Vec3, tile: AtlasTile = WHOLE_TEXTURE,
	cameraVelocity: Vec3 = vec3(0.0, 0.0, 0.0),
): Result<int32, ParticleWriteError> {
	const visual: boolean = streamLayout(context, mesh) == VertexLayout.ParticleVisual;
	if (sys.simTarget == SimTarget.Gpu) {
		const visible: boolean = try shown(sys, visual);
		return writeGpuStream(context, mesh, sys, visual, visible, eye, forward, tile, cameraVelocity);
	}
	let floats: Vec<float32> = lentFloats(w, sys.count * (visual ? PARTICLE_VISUAL_INSTANCE_STRIDE : PARTICLE_INSTANCE_STRIDE));
	const sheet: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const wrote: Result<int32, ParticleWriteError> = visual ?
		writeParticles(
			w, sys, sheet.enabled ? sheetTiles(tile, sheet.numTilesX, sheet.numTilesY) : [tile], eye, forward,
			cameraVelocity, floats,
		) :
		writeParticlePoints(w, sys, eye, forward, floats);
	const sent: boolean = wrote.ok && writeStream(context, mesh, floats, wrote.value).ok;
	w.floats = move floats;
	const written: int32 = try wrote;
	if (!sent) { return Result.err(ParticleWriteError.StreamRefused); }
	return Result.ok(written);
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	import {
		gpuTrailSegments, writeGpuTargetPoints, writeGpuTargetTrails, writeGpuTargetVisuals,
	} from "../particles/system";

	function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3, tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		const segments: int32 = gpuTrailSegments(sys);
		if (segments > 0) {
			if (!reserveStream(context, mesh, segments).ok) { return Result.err(ParticleWriteError.StreamRefused); }
			const buffers = gpuStreamBuffers(context, mesh);
			if (!buffers.ok) { return Result.err(ParticleWriteError.StreamRefused); }
			writeGpuTargetTrails(
				sys, right, up, vec4f(tile.u, tile.v, tile.u2, tile.v2),
				{ instances: buffers.value.instances, record: buffers.value.record },
			);
		}
		const drawn = drawGpuStream(context, mesh, segments > 0);
		return drawn.ok ? Result.ok(drawn.value) : Result.err(ParticleWriteError.StreamRefused);
	}

	function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean, eye: Vec3, forward: Vec3,
		tile: AtlasTile, cameraVelocity: Vec3,
	): Result<int32, ParticleWriteError> {
		const buffers = gpuStreamBuffers(context, mesh);
		if (!buffers.ok) { return Result.err(ParticleWriteError.StreamRefused); }
		const stream = { instances: buffers.value.instances, record: buffers.value.record };
		if (visible && visual) {
			writeGpuTargetVisuals(sys, eye, forward, vec4f(tile.u, tile.v, tile.u2, tile.v2), cameraVelocity, stream);
		} else if (visible) {
			writeGpuTargetPoints(sys, eye, forward, stream);
		}
		const drawn = drawGpuStream(context, mesh, visible);
		if (!drawn.ok) { return Result.err(ParticleWriteError.StreamRefused); }
		return Result.ok(drawn.value);
	}
} else {
	function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3, tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}

	function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean, eye: Vec3, forward: Vec3,
		tile: AtlasTile, cameraVelocity: Vec3,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}
}
