import { GPUBuffer, GPUBufferDescriptor } from "../types.ms";
import { bufferRecords, put, slotIndex, vacate } from "../pool.ms";
import { copyBytes, storeElements } from "./bytes.ms";

struct BufferSlot {
	bytes: Vec<uint8>;
}

export let buffers: Vec<BufferSlot> = [{}];

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	const slot: BufferSlot = { bytes: new Array(descriptor.size) };
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	vacate(buffers, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const index = bufferRecords.slotIndex(buffer.id);
	storeElements(buffers[index].bytes, offset, data);
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	const index = bufferRecords.slotIndex(buffer.id);
	let bytes: Vec<uint8> = new Array(length);
	if (length > 0) { copyBytes(bytes, 0, buffers[index].bytes, offset, length); }
	return bytes;
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	const index = bufferRecords.slotIndex(buffer.id);
	storeElements(buffers[index].bytes, offset, data);
}
