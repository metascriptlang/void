import { FormatInfo } from "../conv.ms";
import { FrameRing } from "../frame.ms";
import {
	COMMITTED,
	Memory,
	Placement,
	closeMemory,
	closedMemory,
	openMemory,
	reclaimMemory,
	releaseNow,
} from "../memory.ms";
import { StateTracker, newTracker } from "../tracker.ms";
import { GPUBuffer } from "../../types.ms";
import { bufferRecords } from "../../pool.ms";

export const NO_TRACKING: int32 = -1;
export const NO_TARGET: int32 = -1;

export struct BufferNative {
	native: uint64;
	placement: Placement;
	address: uint64;
	heap: int32;
	tracked: int32;
	lastUse: uint64;
	slice: uint64;
	pointer: uint64;
}

export struct TextureNative {
	native: uint64;
	placement: Placement;
	info: FormatInfo;
	tracked: int32;
	target: int32;
}

export struct UploadPage {
	native: uint64;
	placement: Placement;
	pointer: uint64;
	capacity: uint64;
	offset: uint64;
	unusedFrames: int32;
}

struct UploadPages {
	pages: Vec<UploadPage>;
}

export struct Resources {
	device: uint64;
	memory: Memory;
	tracker: StateTracker;
	buffers: Vec<BufferNative>;
	textures: Vec<TextureNative>;
	uploads: Vec<UploadPages>;
}

const NO_BUFFER: BufferNative = { native: 0, placement: COMMITTED, address: 0, heap: 0, tracked: NO_TRACKING, lastUse: 0, slice: 0, pointer: 0 };
const NO_FORMAT: FormatInfo = {
	texture: 0,
	shaderResource: 0,
	renderTarget: 0,
	depthStencil: 0,
	blockBytes: 0,
	depth: false,
	stencil: false,
};
export const NO_TEXTURE: TextureNative = { native: 0, placement: COMMITTED, info: NO_FORMAT, tracked: NO_TRACKING, target: NO_TARGET };

@inline export function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }

export function closedResources(): Resources {
	return { device: 0, memory: closedMemory(), tracker: newTracker(), buffers: [NO_BUFFER], textures: [NO_TEXTURE], uploads: [] };
}

export function openResources(device: uint64, frames: int32): Resources {
	let r = closedResources();
	r.device = device;
	r.memory = openMemory(device);
	for (let i: int32 = 0; i < frames; i++) { r.uploads.push({ pages: [] }); }
	return r;
}

export function reclaim(ref r: Resources, completed: uint64): void {
	reclaimMemory(r.memory, completed);
}

export function closeResources(ref r: Resources): void {
	for (const frame of r.uploads) {
		for (const page of frame.pages) { releaseNow(r.memory, page.native, page.placement); }
	}
	closeMemory(r.memory);
	r = closedResources();
}

// The byte offset of this frame's copy of a buffer; 0 unless the buffer rotates per frame slot.
export function frameBase(this buffer: BufferNative, ring: FrameRing): uint64 { return buffer.slice * (ring.frameSlot() as uint64); }

export function rotating(this r: Resources, buffer: GPUBuffer): boolean { return r.buffers[bufferRecords.slotIndex(buffer.id)].slice != 0; }

export function lastUse(this r: Resources, buffer: GPUBuffer): uint64 {
	return r.buffers[bufferRecords.slotIndex(buffer.id)].lastUse;
}
