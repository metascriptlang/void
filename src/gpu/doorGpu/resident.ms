import { isAlive, liveCounts } from "../../webgpu/device.ms";
import { timerBufferCount } from "../gpuTimer";
import { stop } from "../stop";
import { device } from "./device";
import {
	DOOR_STAT_RESIDENT_BUFFER_BYTES,
	DOOR_STAT_RESIDENT_IMAGE_BYTES,
	DOOR_STAT_RESIDENT_TARGET_BYTES,
	countStat,
} from "./stats";
import { uniformRing } from "./uniforms";
import { BufferId, ImageId } from "../handles";

struct Resident { id: uint32; bytes: int64; stat: int32; }

let residentBuffers: Vec<Resident> = [];
let residentTextures: Vec<Resident> = [];

// A device is gone with everything it made, so the ids and bytes of the old one go with it.
export function forgetResidents(): void {
	residentBuffers.length = 0;
	residentTextures.length = 0;
}

function track(ref list: Vec<Resident>, kind: string, made: Resident): void {
	for (let i = 0; i < list.length; i++) {
		if (list[i].id == made.id) { stop(`${kind} ${made.id} is made twice`); }
	}
	list.push(made);
	countStat(made.stat, made.bytes);
}

function untrack(ref list: Vec<Resident>, kind: string, id: uint32): void {
	for (let i = 0; i < list.length; i++) {
		if (list[i].id != id) { continue; }
		countStat(list[i].stat, -list[i].bytes);
		list.splice(i, 1);
		return;
	}
	stop(`destroy of ${kind} ${id}, which the door did not make or already destroyed`);
}

export function trackBuffer(id: BufferId, bytes: int64): void {
	track(residentBuffers, "buffer", { id, bytes, stat: DOOR_STAT_RESIDENT_BUFFER_BYTES });
}

export function untrackBuffer(id: BufferId): void { untrack(residentBuffers, "buffer", id); }

export function trackTexture(id: ImageId, bytes: int64, target: boolean): void {
	const stat = target ? DOOR_STAT_RESIDENT_TARGET_BYTES : DOOR_STAT_RESIDENT_IMAGE_BYTES;
	track(residentTextures, "image", { id, bytes, stat });
}

export function untrackTexture(id: ImageId): void { untrack(residentTextures, "image", id); }

function doorOwnedBuffers(): int32 { return (uniformRing.isAlive() ? 1 : 0) + timerBufferCount(); }

export function doorLiveBuffers(): int32 {
	return device.liveCounts().buffers - doorOwnedBuffers();
}
export function doorLiveImages(): int32 { return device.liveCounts().textures; }
export function doorLiveViews(): int32 { return device.liveCounts().views; }
export function doorLiveSamplers(): int32 { return device.liveCounts().samplers; }
export function doorLiveShaders(): int32 { return device.liveCounts().shaderModules; }
export function doorLivePipelines(): int32 { return device.liveCounts().pipelines; }
