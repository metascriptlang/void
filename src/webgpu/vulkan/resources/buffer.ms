import {
	vulkanBufferCreate,
	vulkanBufferDestroy,
	vulkanBufferZero,
	vulkanCopyBuffer,
	vulkanCopyQueryResults,
	vulkanMappedZero,
} from "../vulkan.h";
import { ACCESS_TRANSFER_WRITE, STAGE_TRANSFER } from "../constants";
import { bufferMemoryKind, bufferRest, bufferUsageFlags } from "../conv";
import { MemoryKind, mappedRange } from "../memory";
import { recordingSerial, streamOpen } from "../queue";
import { ResourceError, checked } from "../status";
import { StateTracker, copyFromBuffer, writeToBuffer } from "../tracker";
import { GPUBuffer, GPUBufferDescriptor, stop } from "../../types.ms";
import { bufferRecords, put, vacate } from "../../pool.ms";
import { flush, flushTracker, queued } from "./barriers";
import { frameBase, rotates, slotWritable } from "./frameSlots";
import { placeBuffer } from "./placement";
import { retire } from "./retire";
import { BufferNative, FRAME_SLOTS, RetiredKind, VulkanResources } from "./state";
import { UPLOAD_ALIGNMENT, alignUp, mappedWrite, upload } from "./upload";

const FILL_ALIGNMENT: uint64 = 4;

export function createBuffer(ref r: VulkanResources, id: uint32, descriptor: GPUBufferDescriptor): Result<void, ResourceError> {
	let size = alignUp(Math.max(descriptor.size, 4 as int64) as uint64, FILL_ALIGNMENT);
	let kind = bufferMemoryKind(descriptor.usage);
	let slice: uint64 = 0;
	if (rotates(descriptor)) {
		slice = alignUp(size, UPLOAD_ALIGNMENT);
		size = slice * FRAME_SLOTS;
		kind = MemoryKind.WriteMappable;
	}
	let native: uint64 = 0;
	try checked(vulkanBufferCreate(size, bufferUsageFlags(descriptor.usage), native));
	const placed = placeBuffer(r, native, kind);
	if (!placed.ok) {
		vulkanBufferDestroy(native);
		return Result.err(placed.error);
	}
	put(r.buffers, id, { native: native, rest: bufferRest(descriptor.usage), memory: placed.value, lastUse: 0, slice: slice });
	return zeroBuffer(r, id, kind, size);
}

function zeroBuffer(ref r: VulkanResources, id: uint32, kind: MemoryKind, size: uint64): Result<void, ResourceError> {
	const index = bufferRecords.slotIndex(id);
	const memory = r.buffers[index].memory;
	if (kind != MemoryKind.DeviceLocal) {
		const range = r.memory.mappedRange(memory, 0, size);
		return checked(vulkanMappedZero(memory.memory, memory.mapped, memory.offset, size, range.offset, range.size));
	}
	try streamOpen(r.commandQueue);
	writeToBuffer(r.queue, r.buffers[index].native, r.buffers[index].rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	let zeroed = flushTracker(r.queue);
	if (zeroed.ok) { zeroed = checked(vulkanBufferZero(r.buffers[index].native, size)); }
	try queued(r, zeroed);
	r.buffers[index].lastUse = recordingSerial(r.commandQueue);
	return Result.ok(null);
}

function recordBufferCopy(
	ref t: StateTracker,
	source: uint64,
	sourceOffset: uint64,
	target: BufferNative,
	targetOffset: uint64,
	bytes: uint64,
): Result<void, ResourceError> {
	copyFromBuffer(t, source);
	writeToBuffer(t, target.native, target.rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	try flushTracker(t);
	return checked(vulkanCopyBuffer(source, sourceOffset, target.native, targetOffset, bytes));
}

export function writeBuffer<T>(ref r: VulkanResources, buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): Result<void, ResourceError> {
	const target = bufferRecords.slotIndex(buffer.id);
	const bytes = (data.length as uint64) * (sizeof T as uint64);
	if (r.buffers[target].slice != 0) {
		try slotWritable(r);
		const at = r.buffers[target].frameBase(r) + (offset as uint64);
		return mappedWrite(r, r.buffers[target].memory, at, data, 0, bytes, bytes, 1);
	}
	const staged = try upload(r, bytes);
	try mappedWrite(r, staged.memory, staged.offset, data, 0, bytes, bytes, 1);
	try queued(r, recordBufferCopy(r.queue, staged.native, staged.offset, r.buffers[target], offset as uint64, bytes));
	r.buffers[target].lastUse = recordingSerial(r.commandQueue);
	return Result.ok(null);
}

export function copyBufferToBuffer(
	ref r: VulkanResources,
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): Result<void, ResourceError> {
	const from = bufferRecords.slotIndex(source.id);
	const target = bufferRecords.slotIndex(destination.id);
	if (r.buffers[target].slice != 0) {
		stop(`copyBufferToBuffer into GPUBuffer ${destination.id}, a transient buffer whose bytes only writeBuffer sets`);
	}
	const at = r.buffers[from].frameBase(r) + (sourceOffset as uint64);
	try recordBufferCopy(r.tracker, r.buffers[from].native, at, r.buffers[target], destinationOffset as uint64, size as uint64);
	r.buffers[from].lastUse = recordingSerial(r.commandQueue);
	r.buffers[target].lastUse = r.buffers[from].lastUse;
	return Result.ok(null);
}

export function copyQueryResults(ref r: VulkanResources, pool: uint64, first: int32, count: int32, destination: GPUBuffer, destinationOffset: int64): Result<void, ResourceError> {
	const target = bufferRecords.slotIndex(destination.id);
	writeToBuffer(r.tracker, r.buffers[target].native, r.buffers[target].rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	try flush(r);
	try checked(vulkanCopyQueryResults(pool, first as uint32, count as uint32, r.buffers[target].native, destinationOffset as uint64));
	r.buffers[target].lastUse = recordingSerial(r.commandQueue);
	return Result.ok(null);
}

export function destroyBuffer(ref r: VulkanResources, id: uint32): void {
	const index = bufferRecords.slotIndex(id);
	retire(r, RetiredKind.Buffer, r.buffers[index].native, r.buffers[index].memory);
	vacate(r.buffers, id);
}
