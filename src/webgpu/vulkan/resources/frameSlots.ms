import { queueWait } from "../queue";
import { ResourceError } from "../status";
import { GPUBuffer, GPUBufferDescriptor, GPUBufferUsage } from "../../types.ms";
import { bufferRecords } from "../../pool.ms";
import { hasFlag } from "../../types/flags.ms";
import { BufferNative, FRAME_SLOTS, VulkanResources } from "./state";
import { submit } from "./submission";

// A transient buffer read in place by draws gets one host-visible copy per frame slot, so writeBuffer is a
// memcpy with no copy and no barrier (sokol _sg_vk_shared_buffer_t; the d3d12 backend's upload-heap ring).
export function rotates(descriptor: GPUBufferDescriptor): boolean {
	const usage = descriptor.usage;
	return descriptor.transient && hasFlag(usage, GPUBufferUsage.COPY_DST as int32)
		&& !hasFlag(usage, GPUBufferUsage.STORAGE as int32) && !hasFlag(usage, GPUBufferUsage.QUERY_RESOLVE as int32)
		&& !hasFlag(usage, GPUBufferUsage.MAP_READ as int32) && !hasFlag(usage, GPUBufferUsage.MAP_WRITE as int32);
}

export function frameBase(this buffer: BufferNative, r: VulkanResources): uint64 {
	return buffer.slice * (r.frames % FRAME_SLOTS);
}

export function rotating(this r: VulkanResources, buffer: GPUBuffer): boolean {
	return r.buffers[bufferRecords.slotIndex(buffer.id)].slice != 0;
}

// The caller's submits only, as the d3d12 ring's `frames`: a frame keeps one slot, and the frame
// FRAME_SLOTS later waits for the submit that last read it before writing it again.
export function frameSubmitted(ref r: VulkanResources, serial: uint64): void {
	r.slotSerials[(r.frames % FRAME_SLOTS) as int32] = serial;
	r.frames += 1;
	r.slotReady = false;
}

export function slotWritable(ref r: VulkanResources): Result<void, ResourceError> {
	if (r.slotReady) { return Result.ok(null); }
	const serial = r.slotSerials[(r.frames % FRAME_SLOTS) as int32];
	if (serial > r.commandQueue.submitted) { try submit(r); }
	if (serial != 0) { try queueWait(r.commandQueue, serial); }
	r.slotReady = true;
	return Result.ok(null);
}
