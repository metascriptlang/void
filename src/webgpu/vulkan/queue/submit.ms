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
import { STAGE_COLOR_ATTACHMENT_OUTPUT } from "../conv";
import { stampEnd } from "../frameTime";
import { VULKAN_OK } from "../status";
import { stop } from "../../types.ms";
import { frameBuffer, outsideOpened, staged } from "./recording";
import { CommandQueue, pending, recorded } from "./state";

function flushFence(ref q: CommandQueue, ref fence: uint64): int32 {
	const slot = q.open;
	const next = q.frames[slot].flushesTaken;
	if (next == q.frames[slot].flushFences.length) {
		let fresh: uint64 = 0;
		const made = vulkanFenceCreate(fresh);
		if (made != VULKAN_OK) { return made; }
		q.frames[slot].flushFences.push(fresh);
	}
	fence = q.frames[slot].flushFences[next];
	q.frames[slot].flushesTaken = next + 1;
	return VULKAN_OK;
}

function ended(ref q: CommandQueue, ref buffers: Vec<uint64>): int32 {
	if (q.transfer != 0) {
		const code = vulkanCommandsEnd(q.transfer);
		if (code != VULKAN_OK) { return code; }
		buffers.push(q.transfer);
	}
	for (const closed of q.closed) { buffers.push(closed); }
	if (recorded(q)) {
		const code = vulkanCommandsEnd(q.commands);
		if (code != VULKAN_OK) { return code; }
		buffers.push(q.commands);
	}
	return VULKAN_OK;
}

function dropFramebuffers(ref q: CommandQueue): void {
	for (const framebuffer of q.framebuffers) { vulkanFramebufferDestroy(framebuffer); }
	q.framebuffers = [];
}

function submitted(ref q: CommandQueue, buffers: Vec<uint64>, wait: uint64, signal: uint64, fence: uint64, owned: boolean): int32 {
	let handles: Vec<uint64> = [0];
	for (let i = 0; i < buffers.length; i++) {
		if (i == 0) { handles[0] = buffers[i]; } else { handles.push(buffers[i]); }
	}
	const stage = wait != 0 ? STAGE_COLOR_ATTACHMENT_OUTPUT : 0;
	const code = vulkanQueueSubmit(handles[0], buffers.length as uint32, wait, stage, signal, fence);
	if (code != VULKAN_OK) { return code; }
	q.submitted += 1;
	const kept: Vec<uint64> = owned ? buffers : [];
	q.submissions.push({ serial: q.submitted, fence: fence, ownsFence: owned, buffers: kept, framebuffers: q.framebuffers });
	q.framebuffers = [];
	return VULKAN_OK;
}

function outsideSubmit(ref q: CommandQueue): int32 {
	const commandsRecorded = recorded(q);
	let buffers: Vec<uint64> = [];
	let fence: uint64 = 0;
	let code = ended(q, buffers);
	if (code == VULKAN_OK) { code = vulkanFenceCreate(fence); }
	if (code == VULKAN_OK) { code = submitted(q, buffers, 0, 0, fence, true); }
	if (code != VULKAN_OK) {
		if (fence != 0) { vulkanFenceDestroy(fence); }
		if (q.transfer != 0) { vulkanCommandsFree(q.pool, q.transfer); }
		for (const closed of q.closed) { vulkanCommandsFree(q.pool, closed); }
		if (commandsRecorded) { vulkanCommandsFree(q.pool, q.commands); }
		dropFramebuffers(q);
	}
	q.transfer = 0;
	q.closed = [];
	if (!commandsRecorded) {
		vulkanRecordInto(q.commands, 0);
		return code;
	}
	const opened = outsideOpened(q);
	return code != VULKAN_OK ? code : opened;
}

function frameFlush(ref q: CommandQueue): int32 {
	const slot = q.open;
	const commandsRecorded = recorded(q);
	let buffers: Vec<uint64> = [];
	let fence: uint64 = 0;
	let code = ended(q, buffers);
	if (code == VULKAN_OK) { code = flushFence(q, fence); }
	const wait = q.screen && q.waitPending ? q.frames[slot].acquire : 0;
	if (code == VULKAN_OK) { code = submitted(q, buffers, wait, 0, fence, false); }
	if (code != VULKAN_OK) {
		dropFramebuffers(q);
		return code;
	}
	if (wait != 0) { q.waitPending = false; }
	q.frames[slot].serial = q.submitted;
	q.transfer = 0;
	q.closed = [];
	if (!commandsRecorded) {
		vulkanRecordInto(q.commands, 0);
		return VULKAN_OK;
	}
	let commands: uint64 = 0;
	const taken = frameBuffer(q, commands);
	if (taken != VULKAN_OK) { return taken; }
	staged(q, commands);
	return VULKAN_OK;
}

export function queueSubmit(ref q: CommandQueue, ref serial: uint64): int32 {
	serial = q.submitted;
	if (!pending(q)) { return VULKAN_OK; }
	const ready = vulkanSubmitReady();
	if (ready != VULKAN_OK) { return ready; }
	const code = q.open >= 0 ? frameFlush(q) : outsideSubmit(q);
	serial = q.submitted;
	return code;
}

// Impeller's split (context_vk.cc:726-748, khr_swapchain_impl_vk.cc:486-494 @6c7c938): work recorded
// before the screen pass is submitted without waiting on the swapchain image's acquire.
export function queueScreen(ref q: CommandQueue, ref serial: uint64): int32 {
	serial = q.submitted;
	if (q.open < 0 || q.screen) { return VULKAN_OK; }
	let code = VULKAN_OK;
	if (vulkanPassOpen() == 0 && pending(q)) {
		code = vulkanSubmitReady();
		if (code == VULKAN_OK) { code = frameFlush(q); }
	}
	q.screen = true;
	serial = q.submitted;
	return code;
}

// ANGLE's submit at a framebuffer boundary (ContextVk.cpp:6195-6227 @dd43f14), as the Mali GLES driver
// kicks at an FBO switch: one batched submit measured 1.3 ms later ready latency on the Seeker's Mali,
// and ANGLE's own gate (1024 writes or an idle queue) never fired there (void-vulkan ready-latency R8).
export function queuePassEnded(ref q: CommandQueue, ref serial: uint64): int32 {
	serial = q.submitted;
	if (q.open < 0 || q.screen || vulkanPassOpen() != 0 || !pending(q)) { return VULKAN_OK; }
	let code = vulkanSubmitReady();
	if (code == VULKAN_OK) { code = frameFlush(q); }
	serial = q.submitted;
	return code;
}

export function queueEndFrame(ref q: CommandQueue, present: uint64, ref serial: uint64): int32 {
	if (q.open < 0) { stop("vulkan: a frame ends with no frame open"); }
	if (present != 0 && !q.holding) { stop("vulkan: a frame that acquired no swapchain image ends by presenting one"); }
	if (present == 0 && q.holding) { stop("vulkan: a frame that acquired a swapchain image ends without presenting it"); }
	serial = q.submitted;
	const ready = vulkanSubmitReady();
	if (ready != VULKAN_OK) { return ready; }
	const slot = q.open;
	let buffers: Vec<uint64> = [];
	let code = recorded(q) ? stampEnd(q.time, slot) : VULKAN_OK;
	if (code == VULKAN_OK) { code = ended(q, buffers); }
	const wait = q.waitPending ? q.frames[slot].acquire : 0;
	if (code == VULKAN_OK) { code = submitted(q, buffers, wait, present, q.frames[slot].fence, false); }
	if (code == VULKAN_OK) {
		q.frames[slot].serial = q.submitted;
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
	serial = q.submitted;
	return code;
}
