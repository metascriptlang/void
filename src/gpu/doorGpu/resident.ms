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

struct ResidentBuffer { id: uint32; bytes: int64; }
struct ResidentTexture { id: uint32; bytes: int64; stat: int32; }

let residentBuffers: Vec<ResidentBuffer> = [];
let residentTextures: Vec<ResidentTexture> = [];

// A device is gone with everything it made, so the ids and bytes of the old one go with it.
export function forgetResidents(): void {
	residentBuffers.length = 0;
	residentTextures.length = 0;
}

export function trackBuffer(id: uint32, bytes: int64): void {
	for (let i = 0; i < residentBuffers.length; i++) {
		if (residentBuffers[i].id == id) { stop("buffer " + String(id) + " is made twice"); }
	}
	residentBuffers.push({ id, bytes });
	countStat(DOOR_STAT_RESIDENT_BUFFER_BYTES, bytes);
}

export function untrackBuffer(id: uint32): void {
	for (let i = 0; i < residentBuffers.length; i++) {
		if (residentBuffers[i].id == id) {
			countStat(DOOR_STAT_RESIDENT_BUFFER_BYTES, -residentBuffers[i].bytes);
			residentBuffers.splice(i, 1);
			return;
		}
	}
	stop("destroy of buffer " + String(id) + ", which the door did not make or already destroyed");
}

export function trackTexture(id: uint32, bytes: int64, target: boolean): void {
	for (let i = 0; i < residentTextures.length; i++) {
		if (residentTextures[i].id == id) { stop("image " + String(id) + " is made twice"); }
	}
	const stat = target ? DOOR_STAT_RESIDENT_TARGET_BYTES : DOOR_STAT_RESIDENT_IMAGE_BYTES;
	residentTextures.push({ id, bytes, stat });
	countStat(stat, bytes);
}

export function untrackTexture(id: uint32): void {
	for (let i = 0; i < residentTextures.length; i++) {
		if (residentTextures[i].id == id) {
			countStat(residentTextures[i].stat, -residentTextures[i].bytes);
			residentTextures.splice(i, 1);
			return;
		}
	}
	stop("destroy of image " + String(id) + ", which the door did not make or already destroyed");
}

function doorOwnedBuffers(): int32 { return (uniformRing.isAlive() ? 1 : 0) + timerBufferCount(); }

export function doorLiveBuffers(): int32 {
	return device.liveCounts().buffers - doorOwnedBuffers();
}
export function doorLiveImages(): int32 { return device.liveCounts().textures; }
export function doorLiveViews(): int32 { return device.liveCounts().views; }
export function doorLiveSamplers(): int32 { return device.liveCounts().samplers; }
export function doorLiveShaders(): int32 { return device.liveCounts().shaderModules; }
export function doorLivePipelines(): int32 { return device.liveCounts().pipelines; }
