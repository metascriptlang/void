import {
	vulkanCommandsEnd,
	vulkanCommandsFree,
	vulkanFenceCreate,
	vulkanFenceDestroy,
	vulkanFramebufferDestroy,
	vulkanPassOpen,
	vulkanQueueSubmit,
	vulkanRecordInto,
	vulkanSubmitReady,
} from "../vulkan.h";
import { STAGE_COLOR_ATTACHMENT_OUTPUT } from "../constants";
import { stampEnd } from "../frameTime";
import { ResourceError, checked } from "../status";
import { stop } from "../../types.ms";
import { frameBuffer, outsideOpened, staged } from "./recording";
import { CommandQueue, FrameSlot, pending, recorded } from "./state";

function flushFence(ref frame: FrameSlot): Result<uint64, ResourceError> {
	if (frame.flushesTaken == frame.flushFences.length) {
		let fresh: uint64 = 0;
		try checked(vulkanFenceCreate(fresh));
		frame.flushFences.push(fresh);
	}
	const fence = frame.flushFences[frame.flushesTaken];
	frame.flushesTaken += 1;
	return Result.ok(fence);
}

function ended(q: CommandQueue): Result<Vec<uint64>, ResourceError> {
	let buffers: Vec<uint64> = [];
	if (q.transfer != 0) {
		try checked(vulkanCommandsEnd(q.transfer));
		buffers.push(q.transfer);
	}
	for (const closed of q.closed) { buffers.push(closed); }
	if (recorded(q)) {
		try checked(vulkanCommandsEnd(q.commands));
		buffers.push(q.commands);
	}
	return Result.ok(buffers);
}

function dropFramebuffers(ref q: CommandQueue): void {
	for (const framebuffer of q.framebuffers) { vulkanFramebufferDestroy(framebuffer); }
	q.framebuffers = [];
}

function submitted(
	ref q: CommandQueue,
	buffers: Vec<uint64>,
	wait: uint64,
	signal: uint64,
	fence: uint64,
	owned: boolean,
): Result<void, ResourceError> {
	const handles: Vec<uint64> = buffers.length > 0 ? buffers : [0];
	const stage = wait != 0 ? STAGE_COLOR_ATTACHMENT_OUTPUT : 0;
	const count = buffers.length as uint32;
	try checked(vulkanQueueSubmit(handles[0], count, wait, stage, signal, fence));
	q.submitted += 1;
	q.submissions.push({
		serial: q.submitted,
		fence: fence,
		ownsFence: owned,
		buffers: owned ? buffers : [],
		framebuffers: q.framebuffers,
	});
	q.framebuffers = [];
	return Result.ok(null);
}

function submittedOutside(ref q: CommandQueue): Result<void, ResourceError> {
	const buffers = try ended(q);
	let fence: uint64 = 0;
	try checked(vulkanFenceCreate(fence));
	const sent = submitted(q, buffers, 0, 0, fence, true);
	if (!sent.ok) { vulkanFenceDestroy(fence); }
	return sent;
}

function outsideSubmit(ref q: CommandQueue): Result<void, ResourceError> {
	const commandsRecorded = recorded(q);
	const sent = submittedOutside(q);
	if (!sent.ok) {
		if (q.transfer != 0) { vulkanCommandsFree(q.pool, q.transfer); }
		for (const closed of q.closed) { vulkanCommandsFree(q.pool, closed); }
		if (commandsRecorded) { vulkanCommandsFree(q.pool, q.commands); }
		dropFramebuffers(q);
	}
	q.transfer = 0;
	q.closed = [];
	if (!commandsRecorded) {
		vulkanRecordInto(q.commands, 0);
		return sent;
	}
	const opened = outsideOpened(q);
	return sent.ok ? opened : sent;
}

function submittedFlush(ref q: CommandQueue, wait: uint64): Result<void, ResourceError> {
	const buffers = try ended(q);
	const fence = try flushFence(q.frames[q.open]);
	return submitted(q, buffers, wait, 0, fence, false);
}

function frameFlush(ref q: CommandQueue): Result<void, ResourceError> {
	const commandsRecorded = recorded(q);
	const wait = q.screen && q.waitPending ? q.frames[q.open].acquire : 0;
	const sent = submittedFlush(q, wait);
	if (!sent.ok) {
		dropFramebuffers(q);
		return sent;
	}
	if (wait != 0) { q.waitPending = false; }
	q.frames[q.open].serial = q.submitted;
	q.transfer = 0;
	q.closed = [];
	if (!commandsRecorded) {
		vulkanRecordInto(q.commands, 0);
		return Result.ok(null);
	}
	const commands = try frameBuffer(q.frames[q.open]);
	staged(q, commands);
	return Result.ok(null);
}

export function queueSubmit(ref q: CommandQueue): Result<uint64, ResourceError> {
	if (!pending(q)) { return Result.ok(q.submitted); }
	try checked(vulkanSubmitReady());
	if (q.open >= 0) { try frameFlush(q); } else { try outsideSubmit(q); }
	return Result.ok(q.submitted);
}

// Impeller's split (context_vk.cc:726-748, khr_swapchain_impl_vk.cc:486-494 @6c7c938): work
// recorded before the screen pass is submitted without waiting on the swapchain image's acquire.
export function queueScreen(ref q: CommandQueue): Result<void, ResourceError> {
	if (q.open < 0 || q.screen) { return Result.ok(null); }
	if (vulkanPassOpen() == 0 && pending(q)) {
		try checked(vulkanSubmitReady());
		try frameFlush(q);
	}
	q.screen = true;
	return Result.ok(null);
}

// ANGLE's submit at a framebuffer boundary (ContextVk.cpp:6195-6227 @dd43f14), as the Mali GLES
// driver kicks at an FBO switch: one batched submit measured 1.3 ms later ready latency on the
// Seeker's Mali, and ANGLE's own gate (1024 writes or an idle queue) never fired there (void-vulkan
// ready-latency R8).
export function queuePassEnded(ref q: CommandQueue): Result<void, ResourceError> {
	if (q.open < 0 || q.screen || vulkanPassOpen() != 0 || !pending(q)) { return Result.ok(null); }
	try checked(vulkanSubmitReady());
	return frameFlush(q);
}

function submittedFrame(ref q: CommandQueue, present: uint64): Result<void, ResourceError> {
	if (recorded(q)) { try checked(stampEnd(q.time, q.open)); }
	const buffers = try ended(q);
	const wait = q.waitPending ? q.frames[q.open].acquire : 0;
	return submitted(q, buffers, wait, present, q.frames[q.open].fence, false);
}

export function queueEndFrame(ref q: CommandQueue, present: uint64): Result<uint64, ResourceError> {
	if (q.open < 0) { stop("vulkan: a frame ends with no frame open"); }
	if (present != 0 && !q.holding) {
		stop("vulkan: a frame that acquired no swapchain image ends by presenting one");
	}
	if (present == 0 && q.holding) {
		stop("vulkan: a frame that acquired a swapchain image ends without presenting it");
	}
	try checked(vulkanSubmitReady());
	const sent = submittedFrame(q, present);
	if (sent.ok) {
		q.frames[q.open].serial = q.submitted;
	} else {
		dropFramebuffers(q);
	}
	q.open = -1;
	q.transfer = 0;
	q.closed = [];
	q.holding = false;
	q.waitPending = false;
	q.screen = false;
	staged(q, q.outside);
	if (!sent.ok) { return Result.err(sent.error); }
	return Result.ok(q.submitted);
}
