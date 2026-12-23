import {
	vulkanBufferZero,
	vulkanCopyBuffer,
	vulkanCopyQueryResults,
	vulkanMappedZero,
} from "../vulkan.h";
import { bufferMemoryKind, bufferRest } from "../conv";
import { MemoryKind, mappedRange } from "../memory";
import { recordingSerial, streamOpen } from "../queue";
import { ResourceError, checked } from "../status";
import { StateTracker, copyFromBuffer, copyToBuffer } from "../tracker";
import { GPUBuffer, GPUBufferDescriptor, stop } from "../../types.ms";
import { bufferRecords, put, vacate } from "../../pool.ms";
import { flush, flushTracker, queued } from "./barriers";
import { frameBase, rotates, slotWritable } from "./frameSlots";
import { newBuffer } from "./placement";
import { retire } from "./retire";
import { BufferNative, FRAME_SLOTS, RetiredKind, VulkanResources } from "./state";
import { UPLOAD_ALIGNMENT, alignUp, byteLength, upload, writeBytes } from "./upload";

const FILL_ALIGNMENT: uint64 = 4;

export function createBuffer(
	ref r: VulkanResources,
	id: uint32,
	descriptor: GPUBufferDescriptor,
): Result<void, ResourceError> {
	let size = alignUp(Math.max(descriptor.size, 4 as int64) as uint64, FILL_ALIGNMENT);
	let kind = bufferMemoryKind(descriptor.usage);
	let slice: uint64 = 0;
	if (rotates(descriptor)) {
		slice = alignUp(size, UPLOAD_ALIGNMENT);
		size = slice * FRAME_SLOTS;
		kind = MemoryKind.WriteMappable;
	}
	const buffer = try newBuffer(r, size, descriptor.usage, kind);
	put(r.buffers, id, {
		native: buffer.native,
		rest: bufferRest(descriptor.usage),
		memory: buffer.memory,
		lastUse: 0,
		slice: slice,
	});
	return zeroBuffer(r, bufferRecords.slotIndex(id), kind, size);
}

@inline export function noteBufferUse(ref r: VulkanResources, index: int32): void {
	r.buffers[index].lastUse = recordingSerial(r.commandQueue);
}

export function refuseTransient(r: VulkanResources, call: string, buffer: GPUBuffer): void {
	if (r.rotating(buffer)) {
		stop(
			`${call} into GPUBuffer ${buffer.id}, a transient buffer whose bytes only ` +
				"writeBuffer sets",
		);
	}
}

function zeroBuffer(
	ref r: VulkanResources,
	index: int32,
	kind: MemoryKind,
	size: uint64,
): Result<void, ResourceError> {
	if (kind != MemoryKind.DeviceLocal) {
		const memory = r.buffers[index].memory;
		const range = r.memory.mappedRange(memory, 0, size);
		return checked(vulkanMappedZero(
			memory.memory,
			memory.mapped,
			memory.offset,
			size,
			range.offset,
			range.size,
		));
	}
	const native = r.buffers[index].native;
	try streamOpen(r.commandQueue);
	copyToBuffer(r.queue, native, r.buffers[index].rest);
	let zeroed = flushTracker(r.queue);
	if (zeroed.ok) { zeroed = checked(vulkanBufferZero(native, size)); }
	try queued(r, zeroed);
	noteBufferUse(r, index);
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
	copyToBuffer(t, target.native, target.rest);
	try flushTracker(t);
	return checked(vulkanCopyBuffer(source, sourceOffset, target.native, targetOffset, bytes));
}

export function writeBuffer<T>(
	ref r: VulkanResources,
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): Result<void, ResourceError> {
	const target = bufferRecords.slotIndex(buffer.id);
	const at = offset as uint64;
	if (r.buffers[target].slice != 0) {
		try slotWritable(r);
		const base = r.buffers[target].frameBase(r);
		return writeBytes(r, r.buffers[target].memory, base + at, data);
	}
	const bytes = byteLength(data);
	const staged = try upload(r, bytes);
	try writeBytes(r, staged.memory, staged.offset, data);
	try queued(r, recordBufferCopy(
		r.queue,
		staged.native,
		staged.offset,
		r.buffers[target],
		at,
		bytes,
	));
	noteBufferUse(r, target);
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
	refuseTransient(r, "copyBufferToBuffer", destination);
	try recordBufferCopy(
		r.tracker,
		r.buffers[from].native,
		r.buffers[from].frameBase(r) + (sourceOffset as uint64),
		r.buffers[target],
		destinationOffset as uint64,
		size as uint64,
	);
	noteBufferUse(r, from);
	noteBufferUse(r, target);
	return Result.ok(null);
}

export function copyQueryResults(
	ref r: VulkanResources,
	pool: uint64,
	first: int32,
	count: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): Result<void, ResourceError> {
	const target = bufferRecords.slotIndex(destination.id);
	const native = r.buffers[target].native;
	copyToBuffer(r.tracker, native, r.buffers[target].rest);
	try flush(r);
	try checked(vulkanCopyQueryResults(
		pool,
		first as uint32,
		count as uint32,
		native,
		destinationOffset as uint64,
	));
	noteBufferUse(r, target);
	return Result.ok(null);
}

export function destroyBuffer(ref r: VulkanResources, id: uint32): void {
	const index = bufferRecords.slotIndex(id);
	retire(r, RetiredKind.Buffer, r.buffers[index].native, r.buffers[index].memory);
	vacate(r.buffers, id);
}
