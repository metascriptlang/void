import {
	vulkanCommandsAllocate,
	vulkanCommandsBegin,
	vulkanCommandsEnd,
	vulkanCommandsFree,
	vulkanQueueStream,
	vulkanRecordCount,
	vulkanRecordInto,
	vulkanSubmitReady,
} from "../vulkan.h";
import { VULKAN_OK } from "../status";
import { CommandQueue } from "./state";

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

export function outsideOpened(ref q: CommandQueue): int32 {
	let commands: uint64 = 0;
	const made = outsideBuffer(q, commands);
	if (made != VULKAN_OK) { return made; }
	q.outside = commands;
	staged(q, commands);
	return VULKAN_OK;
}

export function frameBuffer(ref q: CommandQueue, ref commands: uint64): int32 {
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

export function staged(ref q: CommandQueue, commands: uint64): void {
	q.commands = commands;
	q.drawn = false;
	vulkanRecordInto(commands, q.transfer);
	q.mark = vulkanRecordCount();
	q.callerMark = q.mark;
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
