import { GPUBuffer, GPUBufferDescriptor, GPUBufferUsage, labelOf, labelText } from "../types.ms";
import { bufferRecords, put, slotIndex, vacate } from "../pool.ms";
import {
	computePassOpen,
	currentFrame,
	renderPassOpen,
	replacesWrittenBytes,
} from "../validate.ms";
import { invalidateBindings } from "./bound";
import { has } from "./conv";
import { device, sharedStorage } from "./device";
import { DispatchTurns } from "./dispatchTurns";
import { FRAMES_IN_FLIGHT, beginFrame, commandBuffer, openUploads, uploads } from "./frame";
import { stop } from "./stop";
import {
	MtlBufferImpl,
	MtlCommandBufferImpl,
	mtlBlitBufferToBuffer,
	mtlCopyIn,
	mtlCopyOut,
	mtlFramesDone,
	mtlNewBuffer,
	mtlNewMappableBuffer,
	mtlNewStagingBuffer,
	mtlReleaseBuffer,
	mtlSetLabel,
	mtlWaitFrame,
	mtlWaitedFrame,
	mtlWriteBuffer,
} from "./metal.h";

export const NO_BUFFER = null as unknown as Ptr<MtlBufferImpl>;

struct BufferSlot {
	natives: Ptr<MtlBufferImpl>[2];
	active: int32;
	inPlace: boolean;
	gpuUseFrame: int64;
	cpuWriteFrame: int64;
	uploadFrame: int64;
	turns: DispatchTurns;
}

export let buffers: Vec<BufferSlot> = [{}];

export function createBuffer(id: uint32, descriptor: GPUBufferDescriptor): void {
	const usage = descriptor.usage;
	const mapWrite = has(usage, GPUBufferUsage.MAP_WRITE as int32);
	const mapped = mapWrite || has(usage, GPUBufferUsage.MAP_READ as int32);
	const native = mapped
		? mtlNewMappableBuffer(device, descriptor.size, mapWrite ? 1 : 0)
		: mtlNewBuffer(device, descriptor.size, sharedStorage ? 1 : 0);
	if (native == null) { stop(`newBufferWithLength failed for ${labelOf(descriptor.label)}`); }
	mtlSetLabel(native as Ptr<void>, labelText(descriptor.label));
	const slot: BufferSlot = {
		natives: [native, NO_BUFFER],
		active: 0,
		inPlace: mapped ||
			has(usage, GPUBufferUsage.STORAGE as int32) ||
			has(usage, GPUBufferUsage.QUERY_RESOLVE as int32),
		gpuUseFrame: -1,
		cpuWriteFrame: -1,
		uploadFrame: -1,
	};
	put(buffers, id, slot);
}

export function destroyBuffer(buffer: GPUBuffer): void {
	const index = bufferRecords.slotIndex(buffer.id);
	for (let s = 0; s < FRAMES_IN_FLIGHT; s++) {
		if (buffers[index].natives[s] != null) { mtlReleaseBuffer(buffers[index].natives[s]); }
	}
	vacate(buffers, buffer.id);
}

@inline export function liveBuffer(index: int32): Ptr<MtlBufferImpl> {
	return buffers[index].natives[buffers[index].active];
}

export function useBuffer(index: int32): Ptr<MtlBufferImpl> {
	buffers[index].gpuUseFrame = currentFrame();
	return liveBuffer(index);
}

export function writeBuffer<T>(buffer: GPUBuffer, offset: int64, data: Readonly<Span<T>>): void {
	const bytes = (data.length as int64) * (sizeof T as int64);
	const index = bufferRecords.slotIndex(buffer.id);
	if (buffers[index].inPlace) {
		writeBufferInPlace(index, offset, data, bytes);
		return;
	}
	const record = bufferRecords.slots[index];
	if (
		!record.transient &&
		buffers[index].cpuWriteFrame != currentFrame() &&
		!replacesWrittenBytes(index, offset, bytes)
	) {
		uploadBuffer(index, offset, data, bytes);
		return;
	}
	beginFrame();
	if (record.writtenFrame >= 0 && record.writtenFrame != currentFrame() &&
		stillRead(index, record.usedFrame)) {
		nextBufferCopy(index);
	}
	buffers[index].cpuWriteFrame = currentFrame();
	mtlWriteBuffer(liveBuffer(index), offset, data[0], bytes, sharedStorage ? 0 : 1);
}

// GPUI takes an instance buffer back once its frame completed (InstanceBufferPool, metal_renderer.rs:88
// @a923622). An upload is a command buffer mtlFramesDone does not know, over with the frame after it.
function stillRead(index: int32, usedFrame: int64): boolean {
	const uploaded: int64 = buffers[index].uploadFrame;
	return mtlFramesDone(usedFrame) == 0 ||
		(uploaded >= 0 && currentFrame() - uploaded < (FRAMES_IN_FLIGHT as int64));
}

// Committed ahead of the frame's command buffer, so the write lands before every command of the
// frame, as WebGPU orders queue.writeBuffer before the submit that follows it.
function uploadBuffer<T>(index: int32, offset: int64, data: Readonly<Span<T>>, bytes: int64): void {
	openUploads();
	buffers[index].uploadFrame = currentFrame();
	blitWrite(uploads, index, offset, data, bytes);
}

// A buffer a GPU copy writes, or a mappable one, keeps one live copy, so a CPU write joins the
// frame's command buffer behind the earlier copies instead of landing before them.
function writeBufferInPlace<T>(
	index: int32,
	offset: int64,
	data: Readonly<Span<T>>,
	bytes: int64,
): void {
	if (renderPassOpen() || computePassOpen()) {
		stop(
			`writeBuffer on GPUBuffer ${bufferRecords.slots[index].id} inside a pass: ` +
				"its copies are GPU commands",
		);
	}
	beginFrame();
	useBuffer(index);
	blitWrite(commandBuffer, index, offset, data, bytes);
}

function blitWrite<T>(
	commands: Ptr<MtlCommandBufferImpl>,
	index: int32,
	offset: int64,
	data: Readonly<Span<T>>,
	bytes: int64,
): void {
	const staging = mtlNewStagingBuffer(device, data[0], 0, bytes);
	if (staging == null) {
		stop(
			`newBufferWithBytes failed for the write to GPUBuffer ${bufferRecords.slots[index].id}`,
		);
	}
	mtlBlitBufferToBuffer(commands, staging, 0, liveBuffer(index), offset, bytes);
	mtlReleaseBuffer(staging);
}

function nextBufferCopy(index: int32): void {
	const next = 1 - buffers[index].active;
	if (buffers[index].natives[next] == null) {
		const size = bufferRecords.slots[index].size;
		buffers[index].natives[next] = mtlNewBuffer(device, size, sharedStorage ? 1 : 0);
		if (buffers[index].natives[next] == null) {
			stop(`newBufferWithLength failed for GPUBuffer ${bufferRecords.slots[index].id}`);
		}
	}
	buffers[index].active = next;
	invalidateBindings();
}

// A mappable buffer is shared storage, so a mapped range is the buffer's own bytes once the GPU
// work that wrote them is done. The wait is on the frame that last used the buffer, never on a
// later one, so a read a frame or more behind does not wait for the frames since.
export function mapAsync(buffer: GPUBuffer, mode: int32, offset: int64, length: int64): void {
	const index = bufferRecords.slotIndex(buffer.id);
	const used = buffers[index].gpuUseFrame;
	if (used < 0) { return; }
	if (commandBuffer != null && used == currentFrame()) {
		stop(
			`mapAsync on GPUBuffer ${buffer.id} would wait for the frame's command buffer, ` +
				"which is not committed: submit the copy first",
		);
	}
	if (mtlWaitFrame(used) == 0) {
		stop(`mapAsync on GPUBuffer ${buffer.id}: the command buffer that wrote it failed`);
	}
}

export function mapWaitedFrame(): int64 { return mtlWaitedFrame(); }

// A copy of the mapped bytes: WebGPU's ArrayBuffer view has no MetaScript counterpart on a
// native pointer.
export function getMappedRange(buffer: GPUBuffer, offset: int64, length: int64): Vec<uint8> {
	let bytes: Vec<uint8> = new Array(length);
	mtlCopyOut(liveBuffer(bufferRecords.slotIndex(buffer.id)), offset, bytes[0], length);
	return bytes;
}

export function writeMappedRange<T>(
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): void {
	const bytes = (data.length as int64) * (sizeof T as int64);
	mtlCopyIn(liveBuffer(bufferRecords.slotIndex(buffer.id)), offset, data[0], bytes);
}
