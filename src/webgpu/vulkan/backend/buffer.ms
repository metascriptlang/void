import * as resources from "../resources";
import { GPUBuffer, GPUBufferDescriptor } from "../../types.ms";
import { natives, ran, stopOnResource } from "./device";

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	ran("createBuffer", resources.createBuffer(natives, id, descriptor));
}

export function destroyBuffer(buffer: GPUBuffer): void {
	resources.destroyBuffer(natives, buffer.id);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	ran("writeBuffer", resources.writeBuffer(natives, buffer, offset, data));
}

export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	ran("mapAsync", resources.mapAsync(natives, buffer));
}

export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	const read = resources.readMapped(natives, buffer, offset, length);
	if (!read.ok) { stopOnResource("getMappedRange", read.error); }
	return read.value;
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	ran("writeMappedRange", resources.writeMapped(natives, buffer, offset, data));
}
