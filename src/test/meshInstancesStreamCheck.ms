import { NO_BUFFER } from "../gpu/handles";
// A MeshInstances stream keeps the rows it was written: a partial write uploads and changes only
// its rows, and a context change or a growth refills the buffer from them. It makes buffers on a
// device: the dummy device under -d:voidDummy.

when (voidDummy) {
	import { doorSetup, doorShutdown, doorCommit } from "../gpu/doorGpu.ms";
	import { contextGeneration } from "../gpu/door";
	import { VertexLayout } from "../void3d/gpu3d";
	import {
		DrawContext, MeshId, StreamError, MESH_INSTANCE_STRIDE, addStreamMesh, writeStream,
		writeStreamRows, reserveStream, rebuildMeshes, releaseMesh, closeContext, uploadDirtyMeshes,
	} from "../void3d/draw";
}

const RGBA8 = 2;
const NO_DEPTH = 0;

when (voidDummy) {
	function openDevice(): DrawContext {
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		return DrawContext.withUniformCapacity(8);
	}

	function closeDevice(context: DrawContext): void {
		closeContext(context);
		doorShutdown();
	}

	// `count` rows, each the identity moved to x = its row number plus `shift`.
	function rows(count: int32, shift: float32): Vec<float32> {
		let floats: Vec<float32> = [];
		for (let i = 0; i < count; i++) {
			const x: float32 = (i as float32) + shift;
			for (const v of [1.0, 0.0, 0.0, x, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0,
				1.0, 1.0, 1.0, 1.0]) {
				floats.push(v as float32);
			}
		}
		return floats;
	}

	function streamOf(context: DrawContext, capacity: int32, layout: VertexLayout): MeshId {
		const made: Result<MeshId, StreamError> = addStreamMesh(context, capacity, layout);
		if (!made.ok) { unreachable; }
		return made.value;
	}

	function errorOf(result: Result<int32, StreamError>): StreamError | null {
		return result.ok ? null : result.error;
	}

	function xOf(context: DrawContext, stream: MeshId, row: int32): float32 {
		return context.streamRows[stream.index][row * MESH_INSTANCE_STRIDE + 3];
	}

	test "a partial write changes only its rows, once a frame, and counts as a write" {
		const context: DrawContext = openDevice();
		const stream: MeshId = streamOf(context, 4, VertexLayout.MeshInstances);
		assert writeStream(context, stream, rows(3, 0.0), 3).ok;
		assert context.streamRevisionOf(stream) == 1;
		assert errorOf(writeStreamRows(context, stream, 1, rows(1, 9.0), 1)) ==
			StreamError.WrittenThisFrame;
		doorCommit();
		const one: Result<int32, StreamError> = writeStreamRows(context, stream, 1, rows(1, 9.0), 1);
		assert one.ok && one.value == 1;
		assert xOf(context, stream, 0) == 0.0 && xOf(context, stream, 1) == 9.0 &&
			xOf(context, stream, 2) == 2.0;
		assert context.streamRevisionOf(stream) == 2;
		assert context.meshes[stream.index].instanceCount == 3;
		assert errorOf(writeStreamRows(context, stream, 3, rows(1, 0.0), 1)) ==
			StreamError.OverCapacity;
		assert errorOf(writeStreamRows(context, stream, 0, rows(1, 0.0), 2)) ==
			StreamError.ShortInstances;
		const particles: MeshId = streamOf(context, 4, VertexLayout.Particle);
		assert errorOf(writeStreamRows(context, particles, 0, rows(1, 0.0), 1)) ==
			StreamError.NotAStream;
		assert releaseMesh(context, particles).ok;
		assert releaseMesh(context, stream).ok;
		closeDevice(context);
	}

	test "a context change rebuilds the stream from its rows, and a growth keeps them" {
		const context: DrawContext = openDevice();
		const stream: MeshId = streamOf(context, 4, VertexLayout.MeshInstances);
		assert writeStream(context, stream, rows(3, 0.0), 3).ok;
		const generation: int32 = contextGeneration();
		doorShutdown();
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		assert contextGeneration() == generation + 1;
		assert context.meshes[stream.index].isStale(contextGeneration());
		assert rebuildMeshes(context) >= 1;
		assert !context.meshes[stream.index].isStale(contextGeneration());
		assert context.meshes[stream.index].instanceBuffer != NO_BUFFER;
		assert context.meshes[stream.index].instanceCount == 3;
		const grown: Result<int32, StreamError> = reserveStream(context, stream, 8);
		assert grown.ok && grown.value == 8;
		assert context.meshes[stream.index].instanceCount == 3 && xOf(context, stream, 2) == 2.0;
		assert releaseMesh(context, stream).ok;
		closeDevice(context);
	}

	test "a write lands in the frame a growth or a context change remade the stream" {
		const context: DrawContext = openDevice();
		const stream: MeshId = streamOf(context, 4, VertexLayout.MeshInstances);
		assert writeStream(context, stream, rows(3, 0.0), 3).ok;
		doorCommit();
		assert reserveStream(context, stream, 8).ok;
		const grownWrite: Result<int32, StreamError> = writeStream(context, stream, rows(5, 0.0), 5);
		assert grownWrite.ok && grownWrite.value == 5;
		doorCommit();
		doorShutdown();
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		const partial: Result<int32, StreamError> = writeStreamRows(context, stream, 1, rows(1, 7.0), 1);
		assert partial.ok && partial.value == 1;
		assert xOf(context, stream, 0) == 0.0 && xOf(context, stream, 1) == 7.0;
		assert context.meshes[stream.index].instanceCount == 5;
		doorCommit();
		doorShutdown();
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		assert rebuildMeshes(context) >= 1;
		const rebuiltWrite: Result<int32, StreamError> = writeStream(context, stream, rows(2, 0.0), 2);
		assert rebuiltWrite.ok && rebuiltWrite.value == 2;
		doorCommit();
		doorShutdown();
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		assert rebuildMeshes(context) >= 1;
		const uploaded = uploadDirtyMeshes(context);
		assert uploaded.ok && uploaded.value == 1;
		assert errorOf(writeStream(context, stream, rows(2, 0.0), 2)) == StreamError.WrittenThisFrame;
		assert releaseMesh(context, stream).ok;
		closeDevice(context);
	}
}
