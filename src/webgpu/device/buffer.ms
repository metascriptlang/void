import * as backend from "./backend";
import {
	GPUBuffer,
	GPUBufferDescriptor,
	GPUBufferMapState,
	GPUDevice,
	GPUMapMode,
	checkedMapAsync,
	checkedMappedRange,
	checkedUnmap,
} from "../types.ms";
import { checkedBuffer } from "../validate.ms";
import { alive, allocate, bufferRecords, free, slotIndex, store } from "../pool.ms";
import { onDeviceThread, useDevice } from "./deviceThread";

@inline export function createBuffer(
	this self: GPUDevice,
	descriptor: GPUBufferDescriptor,
): GPUBuffer {
	useDevice("GPUDevice.createBuffer");
	defer backend.endUse();
	checkedBuffer(descriptor.size, descriptor.usage);
	const id = allocate(bufferRecords);
	store(bufferRecords, {
		id: id,
		size: descriptor.size,
		usage: descriptor.usage,
		writtenFrame: -1,
		usedFrame: -1,
		transient: descriptor.transient,
	});
	backend.createBuffer(id, descriptor);
	return { id: id };
}

@inline export function destroy(this self: GPUBuffer): void {
	useDevice("GPUBuffer.destroy");
	defer backend.endUse();
	backend.destroyBuffer(self);
	free(bufferRecords, self.id);
}

@inline export function size(this self: GPUBuffer): int64 {
	onDeviceThread("GPUBuffer.size");
	return bufferRecords.slots[bufferRecords.slotIndex(self.id)].size;
}

// mapAsync blocks except on a browser's WebGPU: the buffer is readable or writable on return. There
// the answer comes in the page's event loop, so mapState is asked in a later frame. `size` 0 maps to
// the end.
@inline export function mapAsync(
	this self: GPUBuffer,
	mode: int32,
	offset: int64,
	size: int64,
): void {
	useDevice("GPUBuffer.mapAsync");
	defer backend.endUse();
	const index = bufferRecords.slotIndex(self.id);
	const record = bufferRecords.slots[index];
	const length = checkedMapAsync(
		self.id,
		record.usage,
		record.mapMode,
		record.size,
		mode,
		offset,
		size,
	);
	backend.mapAsync(self, mode, offset, length);
	bufferRecords.slots[index].mapMode = mode;
	bufferRecords.slots[index].mapOffset = offset;
	bufferRecords.slots[index].mapSize = length;
}

function mappedLength(
	member: string,
	buffer: GPUBuffer,
	mode: GPUMapMode,
	offset: int64,
	size: int64,
): int64 {
	const b = bufferRecords.slotIndex(buffer.id);
	return checkedMappedRange(
		member,
		buffer.id,
		bufferRecords.slots[b].size,
		bufferRecords.slots[b].mapMode,
		bufferRecords.slots[b].mapOffset,
		bufferRecords.slots[b].mapSize,
		mode as int32,
		offset,
		size,
	);
}

// "unmapped" after a mapAsync says the map failed, as it does when the device is lost.
@inline export function mapState(this self: GPUBuffer): GPUBufferMapState {
	useDevice("GPUBuffer.mapState");
	defer backend.endUse();
	if (bufferRecords.slots[bufferRecords.slotIndex(self.id)].mapMode == 0) { return "unmapped"; }
	return backend.mapState(self);
}

// A copy of the mapped bytes, not WebGPU's live ArrayBuffer view; a MAP_WRITE buffer takes
// writeMappedRange instead.
@inline export function getMappedRange(
	this self: GPUBuffer,
	offset: int64,
	size: int64,
): Vec<uint8> {
	useDevice("GPUBuffer.getMappedRange");
	defer backend.endUse();
	return backend.getMappedRange(
		self,
		offset,
		mappedLength("getMappedRange", self, GPUMapMode.READ, offset, size),
	);
}

@inline export function writeMappedRange<T>(
	this self: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	useDevice("GPUBuffer.writeMappedRange");
	defer backend.endUse();
	if (data.length == 0) { return; }
	mappedLength(
		"writeMappedRange",
		self,
		GPUMapMode.WRITE,
		offset,
		(data.length as int64) * (sizeof T as int64),
	);
	backend.writeMappedRange(self, offset, data);
}

@inline export function unmap(this self: GPUBuffer): void {
	useDevice("GPUBuffer.unmap");
	defer backend.endUse();
	const index = bufferRecords.slotIndex(self.id);
	checkedUnmap(self.id, bufferRecords.slots[index].mapMode);
	backend.endMap(self);
	bufferRecords.slots[index].mapMode = 0;
}

@inline export function isAlive(this self: GPUBuffer): boolean {
	onDeviceThread("GPUBuffer.isAlive");
	return bufferRecords.alive(self.id);
}
