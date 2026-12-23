import {
	VertexLayout,
	makeIndexBuffer,
	GPU_STREAM_HAS_RECORD,
	makeDrawRecord,
	makeGpuStreamBuffer,
	makeStreamBuffer,
	updateBuffer,
	updateBufferRange,
} from "../gpu3d";
import { contextGeneration, frameIndex } from "../../gpu/door";
import { MeshData } from "../meshData";
import {
	GpuMesh,
	QUAD_VERTEX_COUNT,
	QUAD_INDICES,
	isStale,
	MESH_INSTANCE_STRIDE,
	isStream,
	streamStride,
	streamMesh,
} from "./gpuMesh";
import { MeshId, issuedMesh, hasMesh } from "./handles";
import { DrawContext, VertexStorage, stopOnClosedContext } from "./context";
import { newMesh, freeMesh } from "./meshHolders";
import { doomBuffersOf } from "./doomed";

export enum StreamError {
	StaleMesh,
	NotAStream,
	OverCapacity,
	ShortInstances,
	BufferRefused,
	WrittenThisFrame,
	ForeignMesh,
	// gpuStreamBuffers on a stream the CPU writes.
	WrittenOnCpu,
}

// Who writes a stream's instances: the CPU through writeStream, or a compute pass into
// gpuStreamBuffers, as Godot's GPU particles fill their MultiMesh's instance buffer
// (particles_storage.cpp, _particles_update_instance_buffer @e7cfa29).
export enum StreamWriter {
	Cpu,
	Gpu,
}

export function remakeStream(context: DrawContext, index: int32): Result<int32, StreamError> {
	doomBuffersOf(context, context.meshes[index]);
	const capacity: int32 = context.meshes[index].instanceCapacity;
	const layout = context.meshes[index].layout;
	const floats: int32 = capacity * streamStride(layout);
	const instances: uint32 = context.streamOnGpu[index] ?
		makeGpuStreamBuffer(floats) : makeStreamBuffer(floats);
	if (instances == 0) {
		context.meshes[index] = GpuMesh.streamMesh(capacity, 0, 0, layout);
		return Result.err(StreamError.BufferRefused);
	}
	context.meshes[index] = GpuMesh.streamMesh(capacity, instances, contextGeneration(), layout);
	if (context.streamOnGpu[index] && GPU_STREAM_HAS_RECORD) {
		context.meshes[index].indexBuffer = makeIndexBuffer(QUAD_INDICES[0..QUAD_VERTEX_COUNT]);
		context.meshes[index].indexCount = QUAD_VERTEX_COUNT;
		context.meshes[index].drawRecord = makeDrawRecord();
		if (context.meshes[index].indexBuffer == 0 || context.meshes[index].drawRecord == 0) {
			doomBuffersOf(context, context.meshes[index]);
			context.meshes[index] = GpuMesh.streamMesh(capacity, 0, 0, layout);
			return Result.err(StreamError.BufferRefused);
		}
	}
	const rows: int32 = keptRowCount(context, index);
	if (rows > 0) {
		context.meshes[index].instanceCount = rows;
		context.meshStorage[index] = VertexStorage.Pending;
	}
	return Result.ok(index);
}

function keptRowCount(context: DrawContext, index: int32): int32 {
	return (context.streamRows[index].length as int32) / streamStride(context.meshes[index].layout);
}

export function uploadKeptRows(context: DrawContext, index: int32): boolean {
	const length: int32 = keptRowCount(context, index) * streamStride(context.meshes[index].layout);
	if (!updateBuffer(context.meshes[index].instanceBuffer, context.streamRows[index][0..length])) {
		return false;
	}
	context.meshes[index].writtenFrame = frameIndex();
	context.meshStorage[index] = VertexStorage.Immutable;
	return true;
}

// A refused buffer frees the slot, as a refused addMeshData does.
export function addStreamMesh(
	context: DrawContext,
	capacity: int32,
	layout: VertexLayout = VertexLayout.Particle,
	writer: StreamWriter = StreamWriter.Cpu,
): Result<MeshId, StreamError> {
	if (context.closed) { stopOnClosedContext("addStreamMesh"); }
	if (capacity <= 0 || capacity > 2147483647 / streamStride(layout)) {
		return Result.err(StreamError.OverCapacity);
	}
	const id: MeshId = newMesh(
		context, GpuMesh.streamMesh(capacity, 0, 0, layout), MeshData.empty(),
	);
	context.streamOnGpu[id.index] = writer == StreamWriter.Gpu;
	const made: Result<int32, StreamError> = remakeStream(context, id.index);
	if (!made.ok) {
		freeMesh(context, id.index);
		return Result.err(made.error);
	}
	return Result.ok(id);
}

// Makes room for at least `capacity` instances: a larger stream is remade at the next power of
// two and keeps nothing of its old contents, which the next writeStream fills, except a
// MeshInstances stream, which is refilled from its kept rows; a stream that already holds
// `capacity` is left as it is.
export function reserveStream(
	context: DrawContext,
	id: MeshId,
	capacity: int32,
): Result<int32, StreamError> {
	if (context.closed) { stopOnClosedContext("reserveStream"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (!context.meshes[index].isStream()) { return Result.err(StreamError.NotAStream); }
	const layout = context.meshes[index].layout;
	if (capacity <= 0 || capacity > 2147483647 / streamStride(layout)) {
		return Result.err(StreamError.OverCapacity);
	}
	const held: int32 = context.meshes[index].instanceCapacity;
	if (capacity <= held) { return Result.ok(held); }
	let grown: int32 = held;
	while (grown < capacity) {
		grown = grown > 1073741823 ? capacity : grown * 2;
	}
	if (grown > 2147483647 / streamStride(layout)) { grown = capacity; }
	context.meshes[index].instanceCapacity = grown;
	const _remade: int32 = try remakeStream(context, index);
	return Result.ok(grown);
}

// A stream whose handles are from an older context is made again first: the write that follows
// a context loss is also its rebuild. sokol takes one update per buffer per frame and panics on a
// second in a debug build, so a second write in one frame is refused here instead.
export function writeStream(
	context: DrawContext,
	id: MeshId,
	instances: Readonly<Span<float32>>,
	count: int32,
): Result<int32, StreamError> {
	if (context.closed) { stopOnClosedContext("writeStream"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (!context.meshes[index].isStream()) { return Result.err(StreamError.NotAStream); }
	if (count < 0 || count > context.meshes[index].instanceCapacity) {
		return Result.err(StreamError.OverCapacity);
	}
	const length: int32 = count * streamStride(context.meshes[index].layout);
	if ((instances.length as int32) < length) { return Result.err(StreamError.ShortInstances); }
	if (context.meshes[index].isStale(contextGeneration())) {
		const _remade: int32 = try remakeStream(context, index);
	}
	if (count == 0) {
		context.meshes[index].instanceCount = 0;
		context.meshStorage[index] = VertexStorage.Immutable;
		keepRows(context, index, instances[0..0]);
		return Result.ok(0);
	}
	const frame: uint32 = frameIndex();
	if (context.meshes[index].writtenFrame == frame) {
		return Result.err(StreamError.WrittenThisFrame);
	}
	if (!updateBuffer(context.meshes[index].instanceBuffer, instances[0..length])) {
		context.meshes[index].instanceCount = 0;
		return Result.err(StreamError.BufferRefused);
	}
	context.meshes[index].instanceCount = count;
	context.meshes[index].writtenFrame = frame;
	context.meshStorage[index] = VertexStorage.Immutable;
	keepRows(context, index, instances[0..length]);
	return Result.ok(count);
}

// The buffers of a stream a compute pass writes this frame, remade first when a context loss made
// them stale: the pass fills `instances` and the first two words of `record`, the index and instance
// counts of an indexed indirect draw; the other three stay 0.
export struct GpuStreamBuffers {
	instances: uint32;
	record: uint32;
}

export function gpuStreamBuffers(context: DrawContext, id: MeshId): Result<GpuStreamBuffers, StreamError> {
	if (context.closed) { stopOnClosedContext("gpuStreamBuffers"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (!context.meshes[index].isStream()) { return Result.err(StreamError.NotAStream); }
	if (!context.streamOnGpu[index]) { return Result.err(StreamError.WrittenOnCpu); }
	if (context.meshes[index].isStale(contextGeneration())) {
		const _remade: int32 = try remakeStream(context, index);
	}
	return Result.ok({ instances: context.meshes[index].instanceBuffer, record: context.meshes[index].drawRecord });
}

// The layout `id` was made with; a stale or foreign id answers Particle, and the write refuses it.
export function streamLayout(context: DrawContext, id: MeshId): VertexLayout {
	return context.hasMesh(id) ? context.meshes[id.index].layout : VertexLayout.Particle;
}

// Draws the instances a compute pass writes into the stream this frame, as many as its record says;
// none when `shown` is false.
export function drawGpuStream(context: DrawContext, id: MeshId, shown: boolean): Result<int32, StreamError> {
	const _buffers: GpuStreamBuffers = try gpuStreamBuffers(context, id);
	const index: int32 = id.index;
	context.meshes[index].instanceCount = shown ? context.meshes[index].instanceCapacity : 0;
	context.meshes[index].writtenFrame = frameIndex();
	context.meshStorage[index] = VertexStorage.Immutable;
	return Result.ok(context.meshes[index].instanceCount);
}

function keepRows(context: DrawContext, index: int32, rows: Readonly<Span<float32>>): void {
	if (context.meshes[index].layout != VertexLayout.MeshInstances) { return; }
	let kept: Vec<float32> = [];
	for (const value of rows) { kept.push(value); }
	context.streamRows[index] = move kept;
	context.streamRevisions[index] = context.streamRevisions[index] + 1;
}

// Rows `first` to `first + count` of a MeshInstances stream from `rows`, the rest left as written:
// only those bytes are uploaded. One write a frame, whole or partial, as writeStream takes: the
// device refuses bytes rewritten in the frame that wrote them (webgpu/validate.ms). A stream from
// an older context is remade from its kept rows first.
export function writeStreamRows(
	context: DrawContext,
	id: MeshId,
	first: int32,
	rows: Readonly<Span<float32>>,
	count: int32,
): Result<int32, StreamError> {
	if (context.closed) { stopOnClosedContext("writeStreamRows"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (context.meshes[index].layout != VertexLayout.MeshInstances) {
		return Result.err(StreamError.NotAStream);
	}
	const written: int32 = (context.streamRows[index].length as int32) / MESH_INSTANCE_STRIDE;
	if (first < 0 || count < 0 || first > written || count > written - first) {
		return Result.err(StreamError.OverCapacity);
	}
	const length: int32 = count * MESH_INSTANCE_STRIDE;
	if ((rows.length as int32) < length) { return Result.err(StreamError.ShortInstances); }
	if (context.meshes[index].isStale(contextGeneration())) {
		const _remade: int32 = try remakeStream(context, index);
	}
	if (count == 0) { return Result.ok(0); }
	const frame: uint32 = frameIndex();
	if (context.meshes[index].writtenFrame == frame) {
		return Result.err(StreamError.WrittenThisFrame);
	}
	const at: int32 = first * MESH_INSTANCE_STRIDE;
	const pending: boolean = context.meshStorage[index] == VertexStorage.Pending;
	if (!pending && !updateBufferRange(context.meshes[index].instanceBuffer, (at as int64) * 4,
		rows[0..length])) {
		return Result.err(StreamError.BufferRefused);
	}
	for (let i = 0; i < length; i++) { context.streamRows[index][at + i] = rows[i]; }
	context.streamRevisions[index] = context.streamRevisions[index] + 1;
	if (pending && !uploadKeptRows(context, index)) { return Result.err(StreamError.BufferRefused); }
	context.meshes[index].writtenFrame = frame;
	return Result.ok(count);
}

export function streamRevisionOf(this context: DrawContext, id: MeshId): int32 {
	return context.streamRevisions[id.index];
}
