import {
	GPUBufferUsage,
	GPUTextureUsage,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
} from "../types/constants.ms";
import { GPURenderPassDescriptor } from "../types/descriptors.ms";
import { hasFlag } from "../types/flags.ms";
import { refuse, stop } from "../types/stop.ms";
import { bindGroupRecords, bufferRecords, textureRecords, viewRecords } from "../pool.ms";
import { record, slotIndex } from "../pool/handles.ms";
import { BufferRecord, TextureRecord } from "../pool/records.ms";
import { boundFacts } from "./bound.ms";

let frame: int64 = 0;

@inline export function currentFrame(): int64 { return frame; }

export function resetFrame(): void { frame = 0; }
export function advanceFrame(): void { frame += 1; }

export function bufferRewriteRefusal(
	buffer: BufferRecord,
	member: string,
	offset: int64,
	frame: int64,
): string {
	if (buffer.writtenFrame == frame && offset < buffer.writtenEnd) {
		return `${member} at ${offset} on GPUBuffer ${buffer.id} rewrites bytes this frame ` +
			`already wrote, up to ${buffer.writtenEnd}`;
	}
	return "";
}

export function writeBufferRefusal(
	buffer: BufferRecord,
	offset: int64,
	bytes: int64,
	frame: int64,
): string {
	if (buffer.mapMode != 0) { return `writeBuffer on GPUBuffer ${buffer.id}, which is mapped`; }
	if (!hasFlag(buffer.usage, GPUBufferUsage.COPY_DST as int32)) {
		return `GPUBuffer ${buffer.id} was created without COPY_DST`;
	}
	if (offset < 0 || offset + bytes > buffer.size) {
		return `writeBuffer of ${bytes} bytes at ${offset} overruns GPUBuffer ${buffer.id} of ` +
			`${buffer.size}`;
	}
	if ((offset & 3) != 0) { return `writeBuffer offset ${offset} is not a multiple of 4`; }
	if (!buffer.transient && buffer.usedFrame == frame) {
		return `writeBuffer on GPUBuffer ${buffer.id} after a command this frame read it: write ` +
			"it before its first use in the frame, or create it transient";
	}
	return bufferRewriteRefusal(buffer, "writeBuffer", offset, frame);
}

export function checkedWriteBuffer(index: int32, offset: int64, bytes: int64): void {
	refuse(writeBufferRefusal(bufferRecords.slots[index], offset, bytes, frame));
}
export function checkedBufferRewrite(index: int32, member: string, offset: int64): void {
	refuse(bufferRewriteRefusal(bufferRecords.slots[index], member, offset, frame));
}

// Runs after the backend's write: a backend reads writtenFrame to tell a frame's first write
// (sokol_gfx.h:27536).
export function markBufferWritten(index: int32, offset: int64, bytes: int64): void {
	bufferRecords.slots[index].writtenFrame = frame;
	bufferRecords.slots[index].writtenEnd = offset + bytes;
	bufferRecords.slots[index].writtenExtent = Math.max(
		bufferRecords.slots[index].writtenExtent,
		offset + bytes,
	);
}

export function forgetWrittenBytes(index: int32): void {
	bufferRecords.slots[index].writtenExtent = 0;
}

export function replacesWrittenBytes(index: int32, offset: int64, bytes: int64): boolean {
	return offset == 0 && bytes >= bufferRecords.slots[index].writtenExtent;
}

// After a command of the frame uses a buffer, a writeBuffer to it is refused unless it is
// transient, and after one reads a texture, a writeTexture to it is refused, so an immediate
// backend and a recording one draw the same frame.
export function markBufferUsed(id: uint32): void {
	if (id != 0) { bufferRecords.slots[bufferRecords.slotIndex(id)].usedFrame = frame; }
}

export function markBufferRead(id: uint32): void {
	if (id == 0) { return; }
	const index = bufferRecords.slotIndex(id);
	if (bufferRecords.slots[index].transient && bufferRecords.slots[index].writtenFrame != frame) {
		stop(`transient GPUBuffer ${id} is read in a frame that has not written it`);
	}
	bufferRecords.slots[index].usedFrame = frame;
}

export function markTextureRead(id: uint32): void {
	if (id != 0) { textureRecords.slots[textureRecords.slotIndex(id)].readFrame = frame; }
}

export function markLoadedAttachments(descriptor: GPURenderPassDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		if (attachment.view.id != 0 && attachment.loadOp == "load") {
			markTextureRead(viewRecords.record(attachment.view.id).texture);
		}
	}
	const depth = descriptor.depthStencilAttachment;
	if (depth.view.id != 0 && (depth.depthLoadOp == "load" || depth.stencilLoadOp == "load")) {
		markTextureRead(viewRecords.record(depth.view.id).texture);
	}
}

export function textureReadThisFrame(id: uint32): boolean {
	return textureRecords.record(id).readFrame == frame;
}

export function writeTextureRefusal(texture: TextureRecord, call: string, frame: int64): string {
	if (texture.readFrame == frame) {
		return `${call} on GPUTexture ${texture.id} after a command this frame read it: write ` +
			"it before its first use in the frame, or write a texture no command read this " +
			"frame";
	}
	return "";
}

export function textureWriteRefusal(id: uint32, call: string): string {
	return writeTextureRefusal(textureRecords.record(id), call, frame);
}

export function checkedWriteTexture(id: uint32, call: string): void {
	refuse(textureWriteRefusal(id, call));
	const usage = textureRecords.slots[textureRecords.slotIndex(id)].usage;
	if (!hasFlag(usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`${call} on GPUTexture ${id}, created without COPY_DST`);
	}
}

export function markGroupsRead(groups: int32): void {
	for (let index = 0; index <= GPU_RESOURCE_GROUP; index++) {
		if ((groups & (1 << index)) == 0) { continue; }
		const group = bindGroupRecords.slotIndex(boundFacts.bindGroups[index]);
		for (let i = 0; i < bindGroupRecords.slots[group].entryEnd; i++) {
			markBufferRead(bindGroupRecords.slots[group].buffers[i]);
			markTextureRead(bindGroupRecords.slots[group].textures[i]);
		}
	}
}

export function markVertexRead(slots: int32): void {
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((slots & (1 << slot)) != 0) { markBufferRead(boundFacts.vertexBuffers[slot]); }
	}
}
