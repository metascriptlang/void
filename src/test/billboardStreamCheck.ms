import { NO_BUFFER } from "../gpu/handles";
// A Void-owned billboard stream: made, written, grown and released by the context, so a consumer
// never holds a buffer handle. It makes buffers on a device: the dummy device under -d:voidDummy.

when (voidDummy) {
	import { doorSetup, doorShutdown, doorCommit } from "../gpu/doorGpu.ms";
	import { contextGeneration } from "../gpu/door";
	import { VertexLayout } from "../void3d/gpu3d";
	import { BILLBOARD_INSTANCE_STRIDE } from "../void3d/billboard";
	import {
		DrawContext, MeshId, StreamError, addStreamMesh, writeStream, reserveStream, releaseMesh,
		isQuadShaped, closeContext,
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

	function rows(count: int32): Vec<float32> {
		let floats: Vec<float32> = [];
		for (let i = 0; i < count * BILLBOARD_INSTANCE_STRIDE; i++) { floats.push(i as float32); }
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

	test "a billboard stream takes fifteen floats a row and draws as quads" {
		const context: DrawContext = openDevice();
		const stream: MeshId = streamOf(context, 4, VertexLayout.Billboard);
		assert context.meshes[stream.index].layout == VertexLayout.Billboard;
		assert context.meshes[stream.index].isQuadShaped();
		const three: Vec<float32> = rows(3);
		assert errorOf(writeStream(context, stream, three[0..three.length - 1], 3)) ==
			StreamError.ShortInstances;
		const written: Result<int32, StreamError> = writeStream(context, stream, three, 3);
		assert written.ok && written.value == 3;
		assert context.meshes[stream.index].instanceCount == 3;
		assert releaseMesh(context, stream).ok;
		closeDevice(context);
	}

	test "a write past capacity is refused and reserveStream grows to the next power of two" {
		const context: DrawContext = openDevice();
		const stream: MeshId = streamOf(context, 4, VertexLayout.Billboard);
		const five: Vec<float32> = rows(5);
		assert errorOf(writeStream(context, stream, five, 5)) == StreamError.OverCapacity;
		const before: uint32 = context.meshes[stream.index].instanceBuffer;
		const grown: Result<int32, StreamError> = reserveStream(context, stream, 5);
		assert grown.ok && grown.value == 8;
		assert context.meshes[stream.index].instanceCapacity == 8;
		assert context.meshes[stream.index].instanceBuffer != before;
		assert context.meshes[stream.index].instanceBuffer != NO_BUFFER;
		assert context.meshes[stream.index].layout == VertexLayout.Billboard;
		const kept: Result<int32, StreamError> = reserveStream(context, stream, 6);
		assert kept.ok && kept.value == 8;
		assert errorOf(reserveStream(context, stream, 0)) == StreamError.OverCapacity;
		assert releaseMesh(context, stream).ok;
		closeDevice(context);
	}

	test "a billboard stream takes one write a frame, a changed one the next, and is remade after a context change" {
		const context: DrawContext = openDevice();
		const stream: MeshId = streamOf(context, 4, VertexLayout.Billboard);
		const two: Vec<float32> = rows(2);
		assert writeStream(context, stream, two, 2).ok;
		const three: Vec<float32> = rows(3);
		assert errorOf(writeStream(context, stream, three, 3)) == StreamError.WrittenThisFrame;
		assert context.meshes[stream.index].instanceCount == 2;
		doorCommit();
		const changed: Result<int32, StreamError> = writeStream(context, stream, three, 3);
		assert changed.ok && context.meshes[stream.index].instanceCount == 3;
		const generation: int32 = contextGeneration();
		doorShutdown();
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		assert contextGeneration() == generation + 1;
		assert context.meshes[stream.index].isStale(contextGeneration());
		const remade: Result<int32, StreamError> = writeStream(context, stream, two, 2);
		assert remade.ok && remade.value == 2;
		assert !context.meshes[stream.index].isStale(contextGeneration());
		assert context.meshes[stream.index].instanceBuffer != NO_BUFFER;
		assert context.meshes[stream.index].layout == VertexLayout.Billboard;
		assert releaseMesh(context, stream).ok;
		closeDevice(context);
	}

	test "a reserve within capacity keeps a particle stream's buffer, a released one is stale" {
		const context: DrawContext = openDevice();
		const particles: MeshId = streamOf(context, 16, VertexLayout.Particle);
		const buffer: uint32 = context.meshes[particles.index].instanceBuffer;
		const same: Result<int32, StreamError> = reserveStream(context, particles, 16);
		assert same.ok && same.value == 16;
		assert context.meshes[particles.index].instanceBuffer == buffer;
		assert releaseMesh(context, particles).ok;
		assert errorOf(reserveStream(context, particles, 4)) == StreamError.StaleMesh;
		closeDevice(context);
	}
}
