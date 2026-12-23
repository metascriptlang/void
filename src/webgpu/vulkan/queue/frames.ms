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
import { ResourceError, checked } from "../status";
import { stop } from "../../types.ms";
import { waitThrough } from "./completion";
import { frameBuffer, staged } from "./recording";
import { CommandQueue, FrameSlot, pending } from "./state";

const MAX_FRAMES: int32 = 8;

function frameMade(ref frame: FrameSlot): Result<void, ResourceError> {
	try checked(vulkanCommandPoolCreate(frame.pool));
	try checked(vulkanFenceCreate(frame.fence));
	return checked(vulkanSemaphoreCreate(frame.acquire));
}

export function frameReleased(frame: FrameSlot): void {
	if (frame.fence != 0) { vulkanFenceDestroy(frame.fence); }
	for (const fence of frame.flushFences) { vulkanFenceDestroy(fence); }
	if (frame.acquire != 0) { vulkanSemaphoreDestroy(frame.acquire); }
	if (frame.pool != 0) { vulkanCommandPoolDestroy(frame.pool); }
}

export function queueFramesCreate(ref q: CommandQueue, count: int32): Result<void, ResourceError> {
	if (q.pool == 0) { stop("vulkan: vulkanFramesCreate before the device's queue opened"); }
	if (q.frames.length != 0) { stop("vulkan: vulkanFramesCreate called twice"); }
	if (count < 1 || count > MAX_FRAMES) {
		stop(
			`vulkan: vulkanFramesCreate of ${count} frames, not between 1 and ${MAX_FRAMES}`,
		);
	}
	for (let i = 0; i < count; i++) {
		let frame: FrameSlot = {
			pool: 0,
			buffers: [],
			taken: 0,
			fence: 0,
			flushFences: [],
			flushesTaken: 0,
			acquire: 0,
			serial: 0,
		};
		const made = frameMade(frame);
		if (!made.ok) {
			frameReleased(frame);
			for (const earlier of q.frames) { frameReleased(earlier); }
			q.frames = [];
			return made;
		}
		q.frames.push(frame);
	}
	return checked(openFrameTime(q.time, count));
}

export function queueFrameMs(ref q: CommandQueue): float64 { return takeFrameMs(q.time); }

function frameReset(ref frame: FrameSlot): Result<void, ResourceError> {
	let fences: Vec<uint64> = [frame.fence];
	for (let i = 0; i < frame.flushesTaken; i++) { fences.push(frame.flushFences[i]); }
	try checked(vulkanFencesReset(fences[0], fences.length as uint32));
	try checked(vulkanCommandPoolReset(frame.pool));
	frame.taken = 0;
	frame.flushesTaken = 0;
	return Result.ok(null);
}

export function queueFrameBegin(
	ref q: CommandQueue,
	slot: uint32,
	waitSerial: uint64,
): Result<void, ResourceError> {
	const at = slot as int32;
	if (at >= q.frames.length) {
		stop(
			`vulkan: vulkanFrameBegin slot ${slot} is not below the ${q.frames.length} frames`,
		);
	}
	if (q.open >= 0) { stop(`vulkan: vulkanFrameBegin while frame ${q.open} is open`); }
	if (pending(q)) {
		stop("vulkan: vulkanFrameBegin with work recorded outside a frame and not submitted");
	}
	const last = q.frames[at].serial;
	if (last > waitSerial || waitSerial > q.submitted) {
		stop(
			`vulkan: vulkanFrameBegin slot ${slot} was last submitted at serial ${last}; ` +
				`waiting on ${waitSerial} of ${q.submitted} leaves it in flight`,
		);
	}
	try waitThrough(q, waitSerial);
	try checked(readFrameTime(q.time, at));
	try frameReset(q.frames[at]);
	q.holding = false;
	q.waitPending = false;
	q.screen = false;
	const commands = try frameBuffer(q.frames[at]);
	vulkanRecordInto(commands, 0);
	try checked(stampStart(q.time, at));
	q.open = at;
	staged(q, commands);
	return Result.ok(null);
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
