import {
	DOOR_BUFFER_TRANSIENT, DOOR_BUFFER_VERTEX, doorMakeBuffer, doorMakeBufferOf, doorDestroyBuffer,
	doorAppendBufferOf,
} from "../../gpu/doorGpu.ms";
import { growthTarget } from "../coverage";
import { frame } from "./frame";
import { fail } from "./command";

const MAX_RETIRED_BUFFERS: int32 = 8;
let vbuf: uint32 = 0;
let vbufBytes: int32 = 0;
let buffersMade: int32 = 0;
let buffersFreed: int32 = 0;
const retiredBuf: uint32[] = [];
const closedBuf: uint32[] = [];

export function void2dVertexBufferBytes(): int32 { return vbufBytes; }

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

// Keeps a buffer this frame may still read until the next one; false when too many wait already.
export function retireBuffer(buffer: uint32): boolean {
	if ((retiredBuf.length as int32) >= MAX_RETIRED_BUFFERS) { return false; }
	retiredBuf.push(buffer);
	return true;
}

export function closeBuffer(buffer: uint32): void {
	if (frame.open) { closedBuf.push(buffer); } else { destroyBuffer(buffer); }
}

export function forgetBuffers(): void {
	vbuf = 0;
	vbufBytes = 0;
	retiredBuf.length = 0;
	closedBuf.length = 0;
	buffersMade = 0;
	buffersFreed = 0;
}

export function frameBuffer(): uint32 { return vbuf; }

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
	const want: int32 = growthTarget(vbufBytes, bytes);
	if (want <= vbufBytes) { return true; }
	if (vbuf != 0 && !retireBuffer(vbuf)) {
		console.error(
			`void2d: more than ${MAX_RETIRED_BUFFERS} vertex-buffer growths in one frame — frame dropped`,
		);
		return false;
	}
	vbuf = makeBuffer(DOOR_BUFFER_VERTEX | DOOR_BUFFER_TRANSIENT, want, "frame vertex");
	vbufBytes = want;
	return true;
}

// The byte of the frame's vertex buffer `data` landed at, 0 for none; null drops the frame.
export function appendFrame<T>(data: Readonly<Span<T>>): int32 | null {
	if (data.length == 0) { return 0; }
	const bytes: int64 = (data.length as int64) * (sizeof(T) as int64);
	const at: int64 = doorAppendBufferOf(vbuf, data);
	if (at < 0) {
		frame.dropped++;
		console.error(
			`void2d: ${bytes} bytes did not fit the ` +
			`${vbufBytes}-byte vertex buffer after ${frame.vertexBytes} this frame — frame dropped`,
		);
		return null;
	}
	frame.uploads++;
	frame.uploadBytes += bytes as int32;
	return at as int32;
}
