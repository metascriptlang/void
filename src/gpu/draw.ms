import "./door";
import { stop } from "./stop";
import { doorApplyStorageBindings } from "./doorGpu/bindings";
import {
	DOOR_BUFFER_INDEX,
	DOOR_BUFFER_INDIRECT,
	DOOR_BUFFER_STORAGE,
	DOOR_BUFFER_TRANSIENT,
	DOOR_BUFFER_VERTEX,
	doorAppendBufferOf,
	doorBufferAlive,
	doorDestroyBuffer,
	doorMakeBuffer,
	doorMakeBufferOf,
	doorUpdateBufferOf,
	doorUpdateBufferRangeOf,
} from "./doorGpu/buffers";
import {
	doorApplyPipeline,
	doorApplyStencilReference,
	doorDraw,
	doorDrawCounted,
	doorDrawIndirect,
} from "./doorGpu/draws";
import { DoorStorageBinding } from "./doorGpu/openPass";
import { doorApplyUniformsOf, doorUniformStamp } from "./doorGpu/uniforms";
import {
	DOOR_BINDING_INDEX_BUFFER,
	DOOR_BINDING_LENGTH,
	DOOR_BINDING_SAMPLER,
	DOOR_BINDING_VERTEX_BUFFER,
	DOOR_BINDING_VIEW,
} from "./doorWords.ms";
import { BufferId, PipelineId } from "./handles";

export { DoorStorageBinding } from "./doorGpu/openPass";

export const BINDING_VERTEX_BUFFER: int32 = DOOR_BINDING_VERTEX_BUFFER;
export const BINDING_INDEX_BUFFER: int32 = DOOR_BINDING_INDEX_BUFFER;
export const BINDING_VIEW: int32 = DOOR_BINDING_VIEW;
export const BINDING_SAMPLER: int32 = DOOR_BINDING_SAMPLER;
// The second vertex buffer's offset in bytes, after the door's words.
export const BINDING_VERTEX_OFFSET: int32 = DOOR_BINDING_LENGTH;
export const BINDING_LENGTH: int32 = DOOR_BINDING_LENGTH + 1;

export function makeVertexBuffer(data: Readonly<Span<float32>>): BufferId {
	return doorMakeBufferOf(DOOR_BUFFER_VERTEX, data);
}

export function makeIndexBuffer(data: Readonly<Span<uint16>>): BufferId {
	return doorMakeBufferOf(DOOR_BUFFER_INDEX, data);
}

// The pipeline that draws it selects uint32 indices.
export function makeIndexBuffer32(data: Readonly<Span<uint32>>): BufferId {
	return doorMakeBufferOf(DOOR_BUFFER_INDEX, data);
}

export function makeStreamBuffer(floats: int32): BufferId {
	return doorMakeBuffer(DOOR_BUFFER_VERTEX, [], (floats as int64) * 4);
}

// A stream a GPU pass writes and a draw reads as instances. WebGL2 captures into a vertex buffer and has no
// indirect draw, so its stream draws every instance it has room for.
when (webgl2) {
	export const GPU_STREAM_HAS_RECORD: boolean = false;
	export function makeGpuStreamBuffer(floats: int32): BufferId {
		return makeStreamBuffer(floats);
	}
} else {
	export const GPU_STREAM_HAS_RECORD: boolean = true;
	export function makeGpuStreamBuffer(floats: int32): BufferId {
		return doorMakeBuffer(DOOR_BUFFER_VERTEX | DOOR_BUFFER_STORAGE, [], (floats as int64) * 4);
	}
}

// The indexed indirect draw record a compute pass fills for such a stream.
export function makeDrawRecord(): BufferId {
	const words: uint32[5] = [0, 0, 0, 0, 0];
	return doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, words[0..5]);
}

// Its bytes last one frame: each frame appends to it from its start before drawing from it.
export function makeTransientBuffer(floats: int32): BufferId {
	return doorMakeBuffer(DOOR_BUFFER_VERTEX | DOOR_BUFFER_TRANSIENT, [], (floats as int64) * 4);
}

// One update per buffer per frame, from its start, as sokol's sg_update_buffer allows.
export function updateBuffer(buffer: BufferId, data: Readonly<Span<float32>>): boolean {
	return doorUpdateBufferOf(buffer, data) != 0;
}

// The same from `byteOffset`, so a caller uploads only the range it changed; false when the range
// is misaligned to 4 or past the buffer.
export function updateBufferRange(
	buffer: BufferId, byteOffset: int64, data: Readonly<Span<float32>>,
): boolean {
	return doorUpdateBufferRangeOf(buffer, byteOffset, data) != 0;
}

// The byte offset `data` landed at in `buffer`, after this frame's earlier appends, as sokol's
// sg_append_buffer places it; -1 when it is empty, the buffer is gone or it does not fit.
export function appendBuffer(buffer: BufferId, data: Readonly<Span<float32>>): int32 {
	if (data.length == 0 || doorBufferAlive(buffer) == 0) { return -1; }
	return doorAppendBufferOf(buffer, data) as int32;
}

export function destroyBuffer(buffer: BufferId): void { doorDestroyBuffer(buffer); }

export function applyPipeline(pipeline: PipelineId): void { doorApplyPipeline(pipeline); }

export function applyStencilReference(reference: uint8): void { doorApplyStencilReference(reference); }

export function applyBindings(bindings: Readonly<Span<uint32>>): void {
	applyStorageBindings(bindings, []);
}

// `storage[slot]` fills each storage slot the applied program reads (doorStorageSlotMask).
export function applyStorageBindings(
	bindings: Readonly<Span<uint32>>,
	storage: Readonly<Span<DoorStorageBinding>>,
): void {
	if (bindings.length < BINDING_LENGTH) {
		stop("applyBindings descriptor holds " + String(bindings.length) +
			" of " + String(BINDING_LENGTH) + " words");
	}
	const offsets: int32[2] = [0, bindings[BINDING_VERTEX_OFFSET] as int32];
	doorApplyStorageBindings(bindings[0..DOOR_BINDING_LENGTH], offsets, storage);
}

export function applyUniforms(slot: int32, data: Readonly<Span<float32>>): void {
	doorApplyUniformsOf(slot, data);
}

export function uniformStamp(slot: int32): int32 { return doorUniformStamp(slot); }

export function draw(base: int32, count: int32, instances: int32): void {
	doorDraw(base, count, instances);
}

export function drawIndirect(buffer: BufferId, offset: int64, drawCount: int32): void {
	doorDrawIndirect(buffer, offset, drawCount);
}

// The record of makeDrawRecord, whose offsets stay 0.
export function drawCounted(records: BufferId, offset: int64 = 0): void {
	doorDrawCounted(records, offset);
}
