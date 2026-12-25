import {
	copyBufferToBuffer,
	createBuffer,
	destroy,
	frameIndex,
	isAlive,
	size,
	writeBuffer,
} from "../../webgpu/device.ms";
import { slotOf } from "../../webgpu/pool.ms";
import { GPUBuffer, GPUBufferUsage } from "../../webgpu/types.ms";
import { Feature, requireFeature } from "../feature";
import { device } from "./device";
import { frameEncoder, writeQueue } from "./frame";
import { forgetApplied, stopOnOpenPass } from "./openPass";
import { trackBuffer, untrackBuffer } from "./resident";
import { DOOR_STAT_BUFFER_BYTES, countStat } from "./stats";
import { BufferId, NO_BUFFER } from "../handles";

export const DOOR_BUFFER_VERTEX = 1;
export const DOOR_BUFFER_INDEX = 2;
export const DOOR_BUFFER_INDIRECT = 4;
export const DOOR_BUFFER_STORAGE = 8;
export const DOOR_BUFFER_TRANSIENT = 16;

// By pool slot of the buffer, kept with the id it was made for and the buffer's size, which never
// changes.
struct AppendCursor { buffer: BufferId; frame: uint32; position: int64; size: int64; }

let appendCursors: Vec<AppendCursor> = [];

export function forgetAppends(): void { appendCursors.length = 0; }

function alignedToFour(bytes: int64): int64 {
	return (bytes + 3) & ~(3 as int64);
}

function openBuffer(usage: int32, bytes: int64): GPUBuffer {
	const size = alignedToFour(bytes);
	const buffer = device.createBuffer({
		label: bufferLabel(usage),
		size,
		usage: doorBufferUsage(usage),
		transient: (usage & DOOR_BUFFER_TRANSIENT) != 0,
	});
	if (buffer.id != 0) { trackBuffer(buffer.id as BufferId, size); }
	return buffer;
}

// `data` empty makes a buffer of `size` bytes to fill later; otherwise the buffer is `data`.
export function doorMakeBuffer(usage: int32, data: Readonly<Span<uint8>>, size: int64): BufferId {
	if (data.length > 0) { return doorMakeBufferOf(usage, data); }
	return size > 0 ? openBuffer(usage, size).id as BufferId : NO_BUFFER;
}

export function doorMakeBufferOf<T>(usage: int32, data: Readonly<Span<T>>): BufferId {
	if (data.length == 0) { return NO_BUFFER; }
	const buffer = openBuffer(usage, (data.length as int64) * (sizeof(T) as int64));
	if (buffer.id != 0) { writeQueue().writeBuffer(buffer, 0, data); }
	return buffer.id as BufferId;
}

// A storage buffer also copies out, so a compute result can be read back (doorReadBuffer).
function doorBufferUsage(usage: int32): int32 {
	let flags = GPUBufferUsage.COPY_DST as int32;
	if ((usage & DOOR_BUFFER_VERTEX) != 0) { flags |= GPUBufferUsage.VERTEX as int32; }
	if ((usage & DOOR_BUFFER_INDEX) != 0) { flags |= GPUBufferUsage.INDEX as int32; }
	if ((usage & DOOR_BUFFER_STORAGE) != 0) {
		requireFeature(Feature.StorageBuffers, "makeBuffer with DOOR_BUFFER_STORAGE");
		flags |= (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_SRC as int32);
	}
	if ((usage & DOOR_BUFFER_INDIRECT) != 0) { flags |= GPUBufferUsage.INDIRECT as int32; }
	return flags;
}

function bufferLabel(usage: int32): string {
	if ((usage & DOOR_BUFFER_STORAGE) != 0) { return "makeBuffer storage"; }
	if ((usage & DOOR_BUFFER_INDEX) != 0) { return "makeBuffer index"; }
	if ((usage & DOOR_BUFFER_INDIRECT) != 0) { return "makeBuffer indirect"; }
	return "makeBuffer vertex";
}

// sokol's sg_update_buffer: the whole content from offset 0, refused past the buffer's size.
export function doorUpdateBufferOf<T>(id: BufferId, data: Readonly<Span<T>>): int32 {
	const buffer: GPUBuffer = { id };
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes <= 0 || !buffer.isAlive() || bytes > buffer.size()) { return 0; }
	writeQueue().replaceBuffer(buffer, data);
	countStat(DOOR_STAT_BUFFER_BYTES, bytes);
	return 1;
}

// The same write from a byte offset, so a caller uploads only the ranges it changed; 0 when the
// range is empty, misaligned to 4 or past the buffer's size.
export function doorUpdateBufferRangeOf<T>(
	id: BufferId, byteOffset: int64, data: Readonly<Span<T>>,
): int32 {
	const buffer: GPUBuffer = { id };
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes <= 0 || !buffer.isAlive()) { return 0; }
	if (byteOffset < 0 || (byteOffset & 3) != 0 || byteOffset + bytes > buffer.size()) { return 0; }
	writeQueue().writeBuffer(buffer, byteOffset, data);
	countStat(DOOR_STAT_BUFFER_BYTES, bytes);
	return 1;
}

export function doorCopyBuffer(
	source: BufferId,
	sourceOffset: int64,
	destination: BufferId,
	destinationOffset: int64,
	size: int64,
): void {
	stopOnOpenPass("copyBuffer");
	frameEncoder().copyBufferToBuffer(
		{ id: source }, sourceOffset, { id: destination }, destinationOffset,
		size,
	);
}

function appendCursorOf(id: BufferId, frame: uint32): int32 {
	const slot = slotOf(id);
	while (appendCursors.length <= slot) {
		appendCursors.push({ buffer: NO_BUFFER, frame: 0, position: 0, size: 0 });
	}
	if (appendCursors[slot].buffer != id) {
		const buffer: GPUBuffer = { id };
		appendCursors[slot] = { buffer: id, frame, position: 0, size: buffer.size() };
	}
	return slot;
}

// sokol's sg_append_buffer: each append lands after the last one this frame, 4-byte aligned,
// and returns its offset; the first append of a frame starts at 0. -1 when it does not fit.
export function doorAppendBufferOf<T>(id: BufferId, data: Readonly<Span<T>>): int64 {
	const frame = device.frameIndex();
	const at = appendCursorOf(id, frame);
	if (appendCursors[at].frame != frame) {
		appendCursors[at].frame = frame;
		appendCursors[at].position = 0;
	}
	const offset = appendCursors[at].position;
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (offset + bytes > appendCursors[at].size) { return -1; }
	if (bytes > 0) {
		const buffer: GPUBuffer = { id };
		writeQueue().writeBuffer(buffer, offset, data);
	}
	countStat(DOOR_STAT_BUFFER_BYTES, bytes);
	appendCursors[at].position = alignedToFour(offset + bytes);
	return offset;
}

export function doorDestroyBuffer(id: BufferId): void {
	if (id == NO_BUFFER) { return; }
	untrackBuffer(id);
	forgetApplied();
	const buffer: GPUBuffer = { id };
	buffer.destroy();
	const slot = slotOf(id);
	if (slot < appendCursors.length && appendCursors[slot].buffer == id) {
		appendCursors[slot] = { buffer: NO_BUFFER, frame: 0, position: 0, size: 0 };
	}
}

export function doorBufferAlive(id: BufferId): int32 {
	const buffer: GPUBuffer = { id };
	return buffer.isAlive() ? 1 : 0;
}

export function doorBufferSize(id: BufferId): int64 {
	if (id == NO_BUFFER) { return 0; }
	const buffer: GPUBuffer = { id };
	return buffer.size();
}

test "the buffer usages stay the bits the C layers use" {
	assert DOOR_BUFFER_VERTEX == 1;
	assert DOOR_BUFFER_INDEX == 2;
	assert (DOOR_BUFFER_STORAGE & (DOOR_BUFFER_VERTEX | DOOR_BUFFER_INDEX)) == 0;
}
