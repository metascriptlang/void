import { bufferRecords, slotOf } from "../../pool.ms";
import { GPUBuffer, GPUBufferDescriptor } from "../../types.ms";
import { renderPassOpen } from "../../validate.ms";
import { stop, waitSerial } from "../frame.ms";
import * as resources from "../resources.ms";
import { drained, natives, opened, ran, ring, setLabel, stopOnFrame } from "./device.ms";
import { invalidateBindings } from "./passState.ms";
import { encoding, submitted } from "./queue.ms";

struct BufferUse {
	native: uint64;
	address: uint64;
	base: uint64;
	size: int64;
}

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	opened("createBuffer");
	ran("createBuffer", resources.createBuffer(natives, ring, id, descriptor));
	setLabel(natives.buffers[slotOf(id)].native, descriptor.label);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	resources.destroyBuffer(natives, ring, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	ran("writeBuffer", resources.writeBuffer(natives, ring, buffer, offset, data));
	if (renderPassOpen() && !natives.rotating(buffer)) { invalidateBindings(); }
}

@inline export function usedBuffer(id: uint32, state: uint32): BufferUse {
	const b = bufferRecords.slotIndex(id);
	resources.useBuffer(natives, id, b, state);
	natives.buffers[b].lastUse = ring.recording();
	const base = natives.buffers[b].frameBase(ring);
	return {
		native: natives.buffers[b].native,
		address: natives.buffers[b].address + base,
		base: base,
		size: bufferRecords.slots[b].size,
	};
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	const lastUse = natives.lastUse(buffer);
	if (lastUse > ring.submitted) {
		if (encoding) {
			stop(
				`mapAsync: GPUBuffer ${buffer.id} has work that was not submitted ` +
					"while a command encoder records; submit the encoder first",
			);
		}
		submitted("mapAsync");
	}
	if (lastUse == 0) { return; }
	drained("mapAsync");
	const waited = waitSerial(ring, lastUse);
	if (!waited.ok) { stopOnFrame("mapAsync", waited.error); }
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	const read = resources.readMapped(natives, buffer, offset, length);
	if (!read.ok) { stopOnFrame("getMappedRange", read.error); }
	return read.value;
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	ran("writeMappedRange", resources.writeMapped(natives, buffer, offset, data));
}
