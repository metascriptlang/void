import { GPUBuffer, GPUBufferDescriptor, GPUBufferUsage, GPUMapMode } from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { bufferRecords, put, slotIndex, vacate } from "../pool.ms";
import {
	cachedLimits,
	checkedBufferRewrite,
	currentFrame,
	markBufferWritten,
	replacesWrittenBytes,
} from "../validate.ms";
import { bound } from "./bound";
import {
	cacheBindBuffer,
	cacheInvalidateBuffer,
	cacheRestoreBuffer,
	cacheStoreBuffer,
} from "./cache";
import {
	GL_ARRAY_BUFFER,
	GL_BUFFER,
	GL_DYNAMIC_DRAW,
	GL_ELEMENT_ARRAY_BUFFER,
	GL_STATIC_DRAW,
	GL_STREAM_READ,
} from "./constants";
import { stopOnNoCompute } from "./context";
import { nameObject } from "./debugGroup";
import { deferGlErrorCheck, readDeferredGlError } from "./errors";
import { stop } from "./stop";
import {
	oglBufferData,
	oglBufferSubData,
	oglCopyBytes,
	oglCreateBuffer,
	oglDeleteBuffer,
	oglGetBufferDataUncached,
} from "./glCalls";

export const INFLIGHT_SLOTS = 2;

struct BufferSlot {
	uniform: boolean;
	mapRead: boolean;
	target: int32;
	names: uint32[2];
	slotCount: int32;
	activeSlot: int32;
	shadow: Vec<uint8>;
}

export let buffers: Vec<BufferSlot> = [{}];

@inline export function bufferName(index: int32): uint32 {
	return buffers[index].names[buffers[index].activeSlot];
}

const VERTEX_OR_INDEX = (GPUBufferUsage.VERTEX as int32) | (GPUBufferUsage.INDEX as int32);

function checkBufferUsage(descriptor: GPUBufferDescriptor): void {
	const usage = descriptor.usage;
	const storage = hasFlag(usage, GPUBufferUsage.STORAGE as int32);
	const indirect = hasFlag(usage, GPUBufferUsage.INDIRECT as int32);
	const uniform = hasFlag(usage, GPUBufferUsage.UNIFORM as int32);
	const fetched = hasFlag(usage, VERTEX_OR_INDEX);
	if (storage) { stopOnNoCompute("GPUBufferUsage.STORAGE"); }
	if (indirect) { stopOnNoCompute("GPUBufferUsage.INDIRECT"); }
	if (uniform && fetched) {
		stop("a UNIFORM buffer is a CPU shadow on GL and cannot also be VERTEX or INDEX");
	}
	if (uniform && (storage || indirect)) {
		stop("a UNIFORM buffer is a CPU shadow on GL and cannot also be STORAGE or INDIRECT");
	}
	if (hasFlag(usage, GPUBufferUsage.QUERY_RESOLVE as int32) && (uniform || fetched)) {
		stop("a QUERY_RESOLVE buffer cannot also be UNIFORM, VERTEX or INDEX on GL");
	}
	if (storage && descriptor.size > cachedLimits().maxStorageBufferBindingSize) {
		stop(
			`a STORAGE buffer of ${descriptor.size} bytes is over ` +
				`the limit of ${cachedLimits().maxStorageBufferBindingSize}`,
		);
	}
	when (webgl2) {
		if ((usage & VERTEX_OR_INDEX) == VERTEX_OR_INDEX) {
			stop("WebGL2 binds a buffer as VERTEX or as INDEX, not both");
		}
	}
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	checkBufferUsage(descriptor);
	const usage = descriptor.usage;
	const uniform = hasFlag(usage, GPUBufferUsage.UNIFORM as int32);
	const mapRead = hasFlag(usage, GPUBufferUsage.MAP_READ as int32);
	const storage = hasFlag(usage, GPUBufferUsage.STORAGE as int32);
	const indirect = hasFlag(usage, GPUBufferUsage.INDIRECT as int32);
	const resolve = hasFlag(usage, GPUBufferUsage.QUERY_RESOLVE as int32);
	const writable = hasFlag(usage, GPUBufferUsage.COPY_DST as int32);
	let slot: BufferSlot = {
		uniform: uniform,
		mapRead: mapRead,
		target: hasFlag(usage, GPUBufferUsage.INDEX as int32)
			? GL_ELEMENT_ARRAY_BUFFER
			: GL_ARRAY_BUFFER,
		slotCount: writable && !mapRead && !storage && !indirect && !resolve ? INFLIGHT_SLOTS : 1,
	};
	if (!uniform) {
		if (mapRead) { slot.shadow = new Array(descriptor.size); }
		for (let s = 0; s < slot.slotCount; s++) {
			const name = oglCreateBuffer();
			slot.names[s] = name;
			cacheStoreBuffer(slot.target);
			cacheBindBuffer(slot.target, name);
			// Keep a kernel's buffer STATIC, as Dawn makes every buffer (BufferGL.cpp:81-87
			// @da6952f30): DYNAMIC took 1M particles from 5.0 to 35 ms a frame on a Radeon RX
			// Vega (d87, 2026-12-23).
			oglBufferData(
				slot.target,
				descriptor.size,
				mapRead
					? GL_STREAM_READ
					: (!storage && (writable || resolve) ? GL_DYNAMIC_DRAW : GL_STATIC_DRAW),
			);
			cacheRestoreBuffer(slot.target);
			nameObject(GL_BUFFER, name, descriptor.label);
		}
		deferGlErrorCheck("createBuffer", descriptor.label);
	}
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	const index = bufferRecords.slotIndex(buffer.id);
	if (!buffers[index].uniform) {
		for (let s = 0; s < buffers[index].slotCount; s++) {
			cacheInvalidateBuffer(buffers[index].names[s]);
			oglDeleteBuffer(buffers[index].names[s]);
		}
	}
	vacate(buffers, buffer.id);
}

@inline function roundUp16(bytes: int64): int64 { return (bytes + 15) & ~(15 as int64); }

@inline export function growUniformShadowTo(index: int32, end: int64): void {
	const have = buffers[index].shadow.length as int64;
	if (have >= end) { return; }
	const whole = roundUp16(bufferRecords.slots[index].size);
	const doubled = have * 2 < whole ? have * 2 : whole;
	buffers[index].shadow.length = roundUp16(end > doubled ? end : doubled) as int32;
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const bytes = (data.length as int64) * (sizeof T as int64);
	const index = bufferRecords.slotIndex(buffer.id);
	if (bufferRecords.slots[index].transient || replacesWrittenBytes(index, offset, bytes)) {
		rotateOnFirstWrite(index);
	}
	if (buffers[index].uniform) {
		growUniformShadowTo(index, offset + bytes);
		oglCopyBytes(buffers[index].shadow[0], offset, data[0], bytes);
		bound.uniformsDirty = true;
		return;
	}
	uploadBytes(index, offset, data);
}

export function uploadBytes<T>(index: int32, offset: int64, data: Readonly<Span<T>>): void {
	const target = buffers[index].target;
	cacheStoreBuffer(target);
	cacheBindBuffer(target, bufferName(index));
	oglBufferSubData(target, offset, data[0], (data.length as int64) * (sizeof T as int64));
	cacheRestoreBuffer(target);
}

function rotateOnFirstWrite(index: int32): void {
	if (buffers[index].uniform || bufferRecords.slots[index].writtenFrame == currentFrame()) {
		return;
	}
	buffers[index].activeSlot = (buffers[index].activeSlot + 1) % buffers[index].slotCount;
	bound.vertexDirty = true;
	bound.indexDirty = true;
}

export function claimBufferCopy(index: int32, offset: int64, bytes: int64, member: string): void {
	if (buffers[index].mapRead) { return; }
	checkedBufferRewrite(index, member, offset);
	if (bufferRecords.slots[index].transient || replacesWrittenBytes(index, offset, bytes)) {
		rotateOnFirstWrite(index);
	}
	markBufferWritten(index, offset, bytes);
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	const index = bufferRecords.slotIndex(buffer.id);
	if (mode == (GPUMapMode.READ as int32)) {
		const read = oglGetBufferDataUncached(
			bufferName(index),
			offset,
			buffers[index].shadow[offset],
			length,
		);
		if (read == 0) {
			stop(
				`mapAsync READ of GPUBuffer ${buffer.id}: this GL target cannot read a buffer back`,
			);
		}
		deferGlErrorCheck("mapAsync", null);
		readDeferredGlError();
	}
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	let bytes: Vec<uint8> = new Array(length);
	oglCopyBytes(bytes[0], 0, buffers[bufferRecords.slotIndex(buffer.id)].shadow[offset], length);
	return bytes;
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	uploadBytes(bufferRecords.slotIndex(buffer.id), offset, data);
}

when (webgl2 && !js) {
	// The GL name a draw reads of `buffer`, for feedback.ms to capture into.
	export function bufferNameOf(buffer: GPUBuffer): uint32 {
		const at = bufferRecords.slotIndex(buffer.id);
		return bufferName(at);
	}
}
