import {
	DOOR_BUFFER_INDEX, DOOR_BUFFER_TRANSIENT, DOOR_BUFFER_VERTEX, doorMakeBuffer, doorMakeBufferOf, doorDestroyBuffer,
	doorAppendBufferOf,
} from "../../gpu/doorGpu.ms";
import { INITIAL_BUFFER_BYTES, INITIAL_INDEX_BYTES, growthTarget } from "../coverage";
import { frame } from "./frame";
import { fail } from "./command";

const MAX_RETIRED_BUFFERS: int32 = 8;

class FrameBuffer {
	id: uint32 = 0;
	bytes: int32 = 0;
}

export const vertexFrame: FrameBuffer = new FrameBuffer();
export const indexFrame: FrameBuffer = new FrameBuffer();
let buffersMade: int32 = 0;
let buffersFreed: int32 = 0;
const retiredBuf: uint32[] = [];
const closedBuf: uint32[] = [];

export function void2dVertexBufferBytes(): int32 { return vertexFrame.bytes; }

export function void2dBuffersAlive(): int32 { return buffersMade - buffersFreed; }

function destroyBuffers(buffers: uint32[]): void {
	for (const buffer of buffers) { destroyBuffer(buffer); }
	buffers.length = 0;
}

function destroyBuffer(buffer: uint32): void {
	doorDestroyBuffer(buffer);
	buffersFreed++;
}

export function releaseRetiredBuffers(): void {
	destroyBuffers(retiredBuf);
	destroyBuffers(closedBuf);
}

export function retireBuffer(buffer: uint32): boolean {
	if ((retiredBuf.length as int32) >= MAX_RETIRED_BUFFERS) { return false; }
	retiredBuf.push(buffer);
	return true;
}

export function closeBuffer(buffer: uint32): void {
	if (frame.open) { closedBuf.push(buffer); } else { destroyBuffer(buffer); }
}

export function forgetBuffers(): void {
	for (const buffer of [vertexFrame, indexFrame]) {
		buffer.id = 0;
		buffer.bytes = 0;
	}
	retiredBuf.length = 0;
	closedBuf.length = 0;
	buffersMade = 0;
	buffersFreed = 0;
}

export function makeBuffer(usage: int32, bytes: int32, what: string): uint32 {
	const id: uint32 = doorMakeBuffer(usage, [], bytes as int64);
	if (id == 0) { fail(`void2d: the door made no ${bytes}-byte ${what} buffer`); }
	buffersMade++;
	return id;
}

export function makeStaticBuffer<T>(usage: int32, data: Readonly<Span<T>>, what: string): uint32 {
	const id: uint32 = doorMakeBufferOf(usage, data);
	if (id == 0) { fail(`void2d: the door made no ${what} buffer of ${data.length} elements`); }
	buffersMade++;
	return id;
}

export function ensureVertexBuffer(bytes: int32): boolean {
	return ensureFrame(vertexFrame, DOOR_BUFFER_VERTEX, "vertex", bytes, INITIAL_BUFFER_BYTES);
}

export function ensureIndexBuffer(bytes: int32): boolean {
	return bytes == 0 ||
		ensureFrame(indexFrame, DOOR_BUFFER_INDEX, "index", bytes, INITIAL_INDEX_BYTES);
}

function ensureFrame(
	buffer: FrameBuffer, usage: int32, what: string, bytes: int32, initial: int32,
): boolean {
	const want: int32 = growthTarget(buffer.bytes, bytes, initial);
	if (want <= buffer.bytes) { return true; }
	if (buffer.id != 0 && !retireBuffer(buffer.id)) {
		console.error(
			`void2d: more than ${MAX_RETIRED_BUFFERS} ${what}-buffer growths in one frame — ` +
			"frame dropped",
		);
		return false;
	}
	buffer.id = makeBuffer(usage | DOOR_BUFFER_TRANSIENT, want, `frame ${what}`);
	buffer.bytes = want;
	return true;
}

export function appendFrame<T>(
	data: Readonly<Span<T>>, to: FrameBuffer = vertexFrame,
): int32 | null {
	if (data.length == 0) { return 0; }
	const bytes: int64 = (data.length as int64) * (sizeof(T) as int64);
	const at: int64 = doorAppendBufferOf(to.id, data);
	if (at < 0) {
		frame.dropped++;
		console.error(
			`void2d: ${bytes} bytes did not fit the ${to.bytes}-byte frame buffer after ` +
			`${frame.vertexBytes} of vertices and ${frame.indexBytes} of indices — frame dropped`,
		);
		return null;
	}
	frame.uploads++;
	frame.uploadBytes += bytes as int32;
	return at as int32;
}
