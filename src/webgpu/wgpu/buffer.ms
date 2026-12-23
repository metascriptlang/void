import { GPUBuffer, GPUBufferDescriptor, GPUBufferUsage, labelOf, labelText } from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { bufferRecords, put, slotIndex, vacate } from "../pool.ms";
import { stop } from "./stop";
import { WgBufferImpl, wgCreateBuffer, wgReleaseBuffer, wgWriteBuffer } from "./wgpu.h";

export const NO_BUFFER = null as unknown as Ptr<WgBufferImpl>;

struct BufferSlot {
	native: Ptr<WgBufferImpl>;
}

export let buffers: Vec<BufferSlot> = [{}];

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	const usage = descriptor.usage;
	if (hasFlag(usage, (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.MAP_WRITE as int32))) {
		stop(
			"GPUBufferUsage MAP_READ and MAP_WRITE are not ported to wgpu: mapAsync completes " +
				"in the browser's event loop and cannot block here without ASYNCIFY or JSPI",
		);
	}
	const native = wgCreateBuffer(descriptor.size, usage, labelText(descriptor.label));
	if (native == null) { stop(`wgpuDeviceCreateBuffer failed for ${labelOf(descriptor.label)}`); }
	const slot: BufferSlot = { native: native };
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	const index = bufferRecords.slotIndex(buffer.id);
	wgReleaseBuffer(buffers[index].native);
	vacate(buffers, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	wgWriteBuffer(buffers[bufferRecords.slotIndex(buffer.id)].native, offset, data[0], bytes);
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	stop(
		"mapAsync is not ported to wgpu: wgpuBufferMapAsync completes in the browser's event " +
			"loop, and the build has neither ASYNCIFY nor JSPI to block on it",
	);
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	stop("getMappedRange is not ported to wgpu: it needs mapAsync");
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	stop("writeMappedRange is not ported to wgpu: it needs mapAsync");
}
