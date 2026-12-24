import {
	vulkanCommandPoolCreate,
	vulkanCommandPoolDestroy,
	vulkanCommandPoolReset,
	vulkanCommandsAllocate,
	vulkanCommandsBegin,
	vulkanCommandsEnd,
	vulkanCommandsFree,
	vulkanFenceCreate,
	vulkanFenceDestroy,
	vulkanFenceStatus,
	vulkanFencesReset,
	vulkanFencesWait,
	vulkanFramebufferDestroy,
	vulkanPassOpen,
	vulkanQueueStream,
	vulkanQueueSubmit,
	vulkanRecordCount,
	vulkanRecordInto,
	vulkanSemaphoreCreate,
	vulkanSemaphoreDestroy,
	vulkanSubmitReady,
} from "./vulkan.h";
import { STAGE_COLOR_ATTACHMENT_OUTPUT } from "./conv";
import {
	FrameTime, closeFrameTime, noFrameTime, openFrameTime, readFrameTime, stampEnd, stampStart, takeFrameMs,
} from "./frameTime";
import { stop } from "../types.ms";

@passC("-I../../../deps/vulkan-headers/include");

const VULKAN_OK: int32 = 0;
const VULKAN_NOT_READY: int32 = 12;
const MAX_FRAMES: int32 = 8;

export struct FrameSlot {
	pool: uint64;
	buffers: Vec<uint64>;
	taken: int32;
	fence: uint64;
	flushFences: Vec<uint64>;
	flushesTaken: int32;
	acquire: uint64;
	serial: uint64;
}

struct Submission {
	serial: uint64;
	fence: uint64;
	ownsFence: boolean;
	buffers: Vec<uint64>;
	framebuffers: Vec<uint64>;
}

export struct CommandQueue {
	pool: uint64;
	outside: uint64;
	frames: Vec<FrameSlot>;
	open: int32;
	commands: uint64;
	ahead: uint64;
	drawn: boolean;
	closed: Vec<uint64>;
	transfer: uint64;
	mark: uint64;
	callerMark: uint64;
	framebuffers: Vec<uint64>;
	submissions: Vec<Submission>;
	submitted: uint64;
	completed: uint64;
	holding: boolean;
	waitPending: boolean;
	screen: boolean;
	time: FrameTime;
}

export function closedQueue(): CommandQueue {
	return {
		pool: 0,
		outside: 0,
		frames: [],
		open: -1,
		commands: 0,
		ahead: 0,
		drawn: false,
		closed: [],
		transfer: 0,
		mark: 0,
		callerMark: 0,
		framebuffers: [],
		submissions: [],
		submitted: 0,
		completed: 0,
		holding: false,
		waitPending: false,
		screen: false,
		time: noFrameTime(),
	};
}

export function openQueue(ref q: CommandQueue): int32 {
	let pool: uint64 = 0;
	const made = vulkanCommandPoolCreate(pool);
	if (made != VULKAN_OK) { return made; }
	q.pool = pool;
	return outsideOpened(q);
}

export function closeQueue(ref q: CommandQueue): void {
	for (const submission of q.submissions) { released(q, submission); }
	for (const framebuffer of q.framebuffers) { vulkanFramebufferDestroy(framebuffer); }
	for (const frame of q.frames) { frameReleased(frame); }
	closeFrameTime(q.time);
	if (q.pool != 0) { vulkanCommandPoolDestroy(q.pool); }
	q = closedQueue();
	vulkanRecordInto(0, 0);
}

function outsideBuffer(ref q: CommandQueue, ref commands: uint64): int32 {
	let fresh: uint64 = 0;
	const made = vulkanCommandsAllocate(q.pool, fresh);
	if (made != VULKAN_OK) { return made; }
	const begun = vulkanCommandsBegin(fresh);
	if (begun != VULKAN_OK) {
		vulkanCommandsFree(q.pool, fresh);
		return begun;
	}
	commands = fresh;
	return VULKAN_OK;
}

function outsideOpened(ref q: CommandQueue): int32 {
	let commands: uint64 = 0;
	const made = outsideBuffer(q, commands);
	if (made != VULKAN_OK) { return made; }
	q.outside = commands;
	staged(q, commands);
	return VULKAN_OK;
}

function frameBuffer(ref q: CommandQueue, ref commands: uint64): int32 {
	const slot = q.open;
	if (q.frames[slot].taken == q.frames[slot].buffers.length) {
		let fresh: uint64 = 0;
		const made = vulkanCommandsAllocate(q.frames[slot].pool, fresh);
		if (made != VULKAN_OK) { return made; }
		q.frames[slot].buffers.push(fresh);
	}
	commands = q.frames[slot].buffers[q.frames[slot].taken];
	q.frames[slot].taken += 1;
	return vulkanCommandsBegin(commands);
}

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

function staged(ref q: CommandQueue, commands: uint64): void {
	q.commands = commands;
	q.drawn = false;
	vulkanRecordInto(commands, q.transfer);
	q.mark = vulkanRecordCount();
	q.callerMark = q.mark;
}

function recorded(q: CommandQueue): boolean {
	return q.commands != 0 && vulkanRecordCount() != q.mark;
}

function pending(q: CommandQueue): boolean {
	return q.transfer != 0 || q.closed.length > 0 || recorded(q);
}

export function framing(q: CommandQueue): boolean {
	return q.open >= 0;
}

export function frameUsed(q: CommandQueue): boolean {
	return pending(q) || q.frames[q.open].flushesTaken > 0;
}

export function recordingSerial(q: CommandQueue): uint64 {
	return q.open >= 0 || pending(q) ? q.submitted + 1 : q.submitted;
}

export function recordingPending(q: CommandQueue): boolean {
	return vulkanRecordCount() != q.callerMark;
}

export function held(ref q: CommandQueue): int32 {
	const ready = vulkanSubmitReady();
	if (ready != VULKAN_OK) { return ready; }
	q.callerMark = vulkanRecordCount();
	return VULKAN_OK;
}

export function streamOpen(ref q: CommandQueue): int32 {
	if (q.transfer == 0) {
		let transfer: uint64 = 0;
		const taken = q.open >= 0 ? frameBuffer(q, transfer) : outsideBuffer(q, transfer);
		if (taken != VULKAN_OK) { return taken; }
		q.transfer = transfer;
		vulkanRecordInto(q.commands, transfer);
	}
	return vulkanQueueStream(1);
}

function nextBuffer(ref q: CommandQueue): int32 {
	let commands: uint64 = 0;
	const taken = q.open >= 0 ? frameBuffer(q, commands) : outsideBuffer(q, commands);
	if (taken != VULKAN_OK) { return taken; }
	q.ahead = q.commands;
	q.commands = commands;
	if (q.open < 0) { q.outside = commands; }
	vulkanRecordInto(commands, q.transfer);
	q.mark = vulkanRecordCount();
	return VULKAN_OK;
}

// wgpu-core's close_and_swap (command/mod.rs:576-655 @4fb3cca) and ANGLE's outside-render-pass commands: a
// pass's barriers are known once its draws are recorded, so they go into the buffer submitted ahead of it.
export function passBuffer(ref q: CommandQueue): int32 {
	const code = nextBuffer(q);
	q.drawn = true;
	return code;
}

// A compute pass recorded behind a render pass in one buffer "frequently causes a crash on Qualcomm GPUs"
// (Dawn, PhysicalDeviceVk.cpp:1059-1064, CommandBufferVk.cpp:1390-1400 @da6952f30); no driver minds the split.
export function computeBuffer(ref q: CommandQueue): int32 {
	if (!q.drawn) { return VULKAN_OK; }
	const code = nextBuffer(q);
	if (code != VULKAN_OK) { return code; }
	q.drawn = false;
	return closeAhead(q);
}

export function closedBuffers(q: CommandQueue): int32 { return q.closed.length as int32; }

export function recordAhead(q: CommandQueue): void { vulkanRecordInto(q.ahead, q.transfer); }

export function closeAhead(ref q: CommandQueue): int32 {
	const code = vulkanCommandsEnd(q.ahead);
	q.closed.push(q.ahead);
	q.ahead = 0;
	vulkanRecordInto(q.commands, q.transfer);
	return code;
}

export function keepFramebuffer(ref q: CommandQueue, framebuffer: uint64): void {
	q.framebuffers.push(framebuffer);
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

function frameReleased(frame: FrameSlot): void {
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

function released(q: CommandQueue, submission: Submission): void {
	if (submission.ownsFence) { vulkanFenceDestroy(submission.fence); }
	for (const commands of submission.buffers) { vulkanCommandsFree(q.pool, commands); }
	for (const framebuffer of submission.framebuffers) { vulkanFramebufferDestroy(framebuffer); }
}

function retired(ref q: CommandQueue, count: int32): void {
	if (count == 0) { return; }
	for (let i = 0; i < count; i++) {
		released(q, q.submissions[i]);
		q.completed = q.submissions[i].serial;
	}
	q.submissions.splice(0, count);
}

function waitThrough(ref q: CommandQueue, serial: uint64): int32 {
	if (serial <= q.completed) { return VULKAN_OK; }
	let fences: Vec<uint64> = [];
	let count = 0;
	while (count < q.submissions.length && q.submissions[count].serial <= serial) {
		fences.push(q.submissions[count].fence);
		count++;
	}
	if (count == 0) { return VULKAN_OK; }
	const code = vulkanFencesWait(fences[0], count as uint32);
	if (code != VULKAN_OK) { return code; }
	retired(q, count);
	return VULKAN_OK;
}

export function queueWait(ref q: CommandQueue, serial: uint64): int32 {
	if (serial > q.submitted) { stop(`vulkan: vulkanWaitSerial ${serial} is past the last submission ${q.submitted}`); }
	return waitThrough(q, serial);
}

export function queueCompleted(ref q: CommandQueue, ref serial: uint64): int32 {
	let done = 0;
	let code = VULKAN_OK;
	while (done < q.submissions.length) {
		const status = vulkanFenceStatus(q.submissions[done].fence);
		if (status == VULKAN_NOT_READY) { break; }
		if (status != VULKAN_OK) {
			code = status;
			break;
		}
		done++;
	}
	retired(q, done);
	serial = q.completed;
	return code;
}
