import {
	vulkanCommandPoolCreate,
	vulkanCommandPoolDestroy,
	vulkanCommandPoolReset,
	vulkanFenceCreate,
	vulkanFenceDestroy,
	vulkanFencesReset,
	vulkanRecordInto,
	vulkanSemaphoreCreate,
	vulkanSemaphoreDestroy,
} from "../vulkan.h";
import { openFrameTime, readFrameTime, stampStart, takeFrameMs } from "../frameTime";
import { VULKAN_OK } from "../status";
import { stop } from "../../types.ms";
import { waitThrough } from "./completion";
import { frameBuffer, staged } from "./recording";
import { CommandQueue, FrameSlot, pending } from "./state";

const MAX_FRAMES: int32 = 8;

function frameMade(ref frame: FrameSlot): int32 {
	let pool: uint64 = 0;
	let code = vulkanCommandPoolCreate(pool);
	if (code != VULKAN_OK) { return code; }
	frame.pool = pool;
	let fence: uint64 = 0;
	code = vulkanFenceCreate(fence);
	if (code != VULKAN_OK) { return code; }
	frame.fence = fence;
	let semaphore: uint64 = 0;
	code = vulkanSemaphoreCreate(semaphore);
	if (code != VULKAN_OK) { return code; }
	frame.acquire = semaphore;
	return VULKAN_OK;
}

export function frameReleased(frame: FrameSlot): void {
	if (frame.fence != 0) { vulkanFenceDestroy(frame.fence); }
	for (const fence of frame.flushFences) { vulkanFenceDestroy(fence); }
	if (frame.acquire != 0) { vulkanSemaphoreDestroy(frame.acquire); }
	if (frame.pool != 0) { vulkanCommandPoolDestroy(frame.pool); }
}

export function queueFramesCreate(ref q: CommandQueue, count: int32): int32 {
	if (q.pool == 0) { stop("vulkan: vulkanFramesCreate before the device's queue opened"); }
	if (q.frames.length != 0) { stop("vulkan: vulkanFramesCreate called twice"); }
	if (count < 1 || count > MAX_FRAMES) { stop(`vulkan: vulkanFramesCreate of ${count} frames, not between 1 and ${MAX_FRAMES}`); }
	for (let i = 0; i < count; i++) {
		let frame: FrameSlot = { pool: 0, buffers: [], taken: 0, fence: 0, flushFences: [], flushesTaken: 0, acquire: 0, serial: 0 };
		const code = frameMade(frame);
		if (code != VULKAN_OK) {
			frameReleased(frame);
			for (const made of q.frames) { frameReleased(made); }
			q.frames = [];
			return code;
		}
		q.frames.push(frame);
	}
	return openFrameTime(q.time, count);
}

export function queueFrameMs(ref q: CommandQueue): float64 { return takeFrameMs(q.time); }

export function queueFrameBegin(ref q: CommandQueue, slot: uint32, waitSerial: uint64): int32 {
	const at = slot as int32;
	if (at >= q.frames.length) { stop(`vulkan: vulkanFrameBegin slot ${slot} is not below the ${q.frames.length} frames`); }
	if (q.open >= 0) { stop(`vulkan: vulkanFrameBegin while frame ${q.open} is open`); }
	if (pending(q)) { stop("vulkan: vulkanFrameBegin with work recorded outside a frame and not submitted"); }
	const last = q.frames[at].serial;
	if (last > waitSerial || waitSerial > q.submitted) {
		stop(`vulkan: vulkanFrameBegin slot ${slot} was last submitted at serial ${last}; waiting on ${waitSerial} of ${q.submitted} leaves it in flight`);
	}
	let code = waitThrough(q, waitSerial);
	if (code == VULKAN_OK) { code = readFrameTime(q.time, at); }
	if (code != VULKAN_OK) { return code; }
	let fences: Vec<uint64> = [q.frames[at].fence];
	for (let i = 0; i < q.frames[at].flushesTaken; i++) { fences.push(q.frames[at].flushFences[i]); }
	code = vulkanFencesReset(fences[0], fences.length as uint32);
	if (code != VULKAN_OK) { return code; }
	code = vulkanCommandPoolReset(q.frames[at].pool);
	if (code != VULKAN_OK) { return code; }
	q.frames[at].taken = 0;
	q.frames[at].flushesTaken = 0;
	q.open = at;
	q.holding = false;
	q.waitPending = false;
	q.screen = false;
	let commands: uint64 = 0;
	code = frameBuffer(q, commands);
	if (code == VULKAN_OK) {
		vulkanRecordInto(commands, 0);
		code = stampStart(q.time, at);
	}
	if (code != VULKAN_OK) {
		q.open = -1;
		return code;
	}
	staged(q, commands);
	return VULKAN_OK;
}

export function frameAcquireSemaphore(q: CommandQueue): uint64 {
	if (q.open < 0) { stop("vulkan: vulkanSwapchainAcquire outside a frame"); }
	if (q.holding) { stop("vulkan: vulkanSwapchainAcquire twice in one frame"); }
	return q.frames[q.open].acquire;
}

export function frameAcquired(ref q: CommandQueue): void {
	q.holding = true;
	q.waitPending = true;
}
