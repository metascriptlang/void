import { vulkanMappedRead } from "../vulkan.h";
import { mappedRange } from "../memory";
import { recordingPending } from "../queue";
import { ResourceError, checked } from "../status";
import { GPUBuffer, stop } from "../../types.ms";
import { bufferRecords } from "../../pool.ms";
import { VulkanResources } from "./state";
import { submit, wait } from "./submission";
import { mappedWrite } from "./upload";

export function mapAsync(ref r: VulkanResources, buffer: GPUBuffer): Result<void, ResourceError> {
	const lastUse = r.buffers[bufferRecords.slotIndex(buffer.id)].lastUse;
	if (lastUse > r.commandQueue.submitted) {
		if (recordingPending(r.commandQueue)) {
			stop(`mapAsync: GPUBuffer ${buffer.id} has work that was not submitted while a command encoder records; submit the encoder first`);
		}
		try submit(r);
	}
	if (lastUse == 0) { return Result.ok(null); }
	try wait(r, lastUse);
	return Result.ok(null);
}

export function readMapped(ref r: VulkanResources, buffer: GPUBuffer, offset: int64, size: int64): Result<Vec<uint8>, ResourceError> {
	const memory = r.buffers[bufferRecords.slotIndex(buffer.id)].memory;
	let bytes: Vec<uint8> = new Array(size);
	const range = r.memory.mappedRange(memory, offset as uint64, size as uint64);
	try checked(vulkanMappedRead(
		memory.memory,
		memory.mapped,
		memory.offset + (offset as uint64),
		bytes[0],
		size as uint64,
		range.offset,
		range.size,
	));
	return Result.ok(bytes);
}

export function writeMapped<T>(ref r: VulkanResources, buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): Result<void, ResourceError> {
	const bytes = (data.length as uint64) * (sizeof T as uint64);
	return mappedWrite(r, r.buffers[bufferRecords.slotIndex(buffer.id)].memory, offset as uint64, data, 0, bytes, bytes, 1);
}
