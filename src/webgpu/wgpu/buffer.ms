import {
	GPUBuffer, GPUBufferDescriptor, GPUBufferMapState, GPUBufferUsage, GPUMapMode, labelOf, labelText,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { bufferRecords, put, slotIndex, vacate } from "../pool.ms";
import { destroyBufferAfterSubmit } from "./queue";
import { stop } from "./stop";
import {
	WgBufferImpl, wgBufferMapState, wgCreateBuffer, wgMapBuffer, wgReadMapped,
	wgUnmapBuffer, wgWriteBuffer,
} from "./wgpu.h";

export const NO_BUFFER = null as unknown as Ptr<WgBufferImpl>;

struct BufferSlot {
	native: Ptr<WgBufferImpl>;
}

export let buffers: Vec<BufferSlot> = [{}];

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	const usage = descriptor.usage;
	if (hasFlag(usage, GPUBufferUsage.MAP_WRITE as int32)) {
		stop("GPUBufferUsage MAP_WRITE is not ported to wgpu: writeBuffer uploads there");
	}
	const native = wgCreateBuffer(descriptor.size, usage, labelText(descriptor.label));
	if (native == null) { stop(`wgpuDeviceCreateBuffer failed for ${labelOf(descriptor.label)}`); }
	const slot: BufferSlot = { native: native };
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	destroyBufferAfterSubmit(buffers[bufferRecords.slotIndex(buffer.id)].native);
	vacate(buffers, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	wgWriteBuffer(buffers[bufferRecords.slotIndex(buffer.id)].native, offset, data[0], bytes);
}

const MAP_PENDING = 2;
const MAP_MAPPED = 3;

function nativeOf(buffer: GPUBuffer): Ptr<WgBufferImpl> {
	return buffers[bufferRecords.slotIndex(buffer.id)].native;
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	if (mode != (GPUMapMode.READ as int32)) { stop("mapAsync WRITE is not ported to wgpu"); }
	wgMapBuffer(nativeOf(buffer), offset, length);
}

export function mapState(buffer: GPUBuffer): GPUBufferMapState {
	return match (wgBufferMapState(nativeOf(buffer))) {
		MAP_PENDING => "pending",
		MAP_MAPPED => "mapped",
		_ => "unmapped",
	};
}

export function endMap(buffer: GPUBuffer): void { wgUnmapBuffer(nativeOf(buffer)); }

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	let bytes: Vec<uint8> = new Array(length);
	if (wgReadMapped(nativeOf(buffer), offset, bytes[0], length) == 0) {
		stop(`getMappedRange of GPUBuffer ${buffer.id}, whose map has not been answered; ` +
			"mapState says when");
	}
	return bytes;
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	stop("writeMappedRange is not ported to wgpu: writeBuffer uploads there");
}
