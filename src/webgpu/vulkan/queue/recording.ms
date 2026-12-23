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
import { ResourceError, checked } from "../status";
import { CommandQueue, FrameSlot } from "./state";

function outsideBuffer(ref q: CommandQueue): Result<uint64, ResourceError> {
	let commands: uint64 = 0;
	try checked(vulkanCommandsAllocate(q.pool, commands));
	const begun = checked(vulkanCommandsBegin(commands));
	if (!begun.ok) {
		vulkanCommandsFree(q.pool, commands);
		return Result.err(begun.error);
	}
	return Result.ok(commands);
}

export function outsideOpened(ref q: CommandQueue): Result<void, ResourceError> {
	q.outside = try outsideBuffer(q);
	staged(q, q.outside);
	return Result.ok(null);
}

export function frameBuffer(ref frame: FrameSlot): Result<uint64, ResourceError> {
	if (frame.taken == frame.buffers.length) {
		let fresh: uint64 = 0;
		try checked(vulkanCommandsAllocate(frame.pool, fresh));
		frame.buffers.push(fresh);
	}
	const commands = frame.buffers[frame.taken];
	frame.taken += 1;
	try checked(vulkanCommandsBegin(commands));
	return Result.ok(commands);
}

function freshBuffer(ref q: CommandQueue): Result<uint64, ResourceError> {
	return q.open >= 0 ? frameBuffer(q.frames[q.open]) : outsideBuffer(q);
}

export function staged(ref q: CommandQueue, commands: uint64): void {
	q.commands = commands;
	q.drawn = false;
	vulkanRecordInto(commands, q.transfer);
	q.mark = vulkanRecordCount();
	q.callerMark = q.mark;
}

export function held(ref q: CommandQueue): Result<void, ResourceError> {
	try checked(vulkanSubmitReady());
	q.callerMark = vulkanRecordCount();
	return Result.ok(null);
}

export function streamOpen(ref q: CommandQueue): Result<void, ResourceError> {
	if (q.transfer == 0) {
		q.transfer = try freshBuffer(q);
		vulkanRecordInto(q.commands, q.transfer);
	}
	return checked(vulkanQueueStream(1));
}

function nextBuffer(ref q: CommandQueue): Result<void, ResourceError> {
	const commands = try freshBuffer(q);
	q.ahead = q.commands;
	q.commands = commands;
	if (q.open < 0) { q.outside = commands; }
	vulkanRecordInto(commands, q.transfer);
	q.mark = vulkanRecordCount();
	return Result.ok(null);
}

// wgpu-core's close_and_swap (command/mod.rs:576-655 @4fb3cca) and ANGLE's outside-render-pass
// commands: a pass's barriers are known once its draws are recorded, so they go into the buffer
// submitted ahead of it.
export function passBuffer(ref q: CommandQueue): Result<void, ResourceError> {
	try nextBuffer(q);
	q.drawn = true;
	return Result.ok(null);
}

// A compute pass recorded behind a render pass in one buffer "frequently causes a crash on Qualcomm
// GPUs" (Dawn, PhysicalDeviceVk.cpp:1059-1064, CommandBufferVk.cpp:1390-1400 @da6952f30); no driver
// minds the split.
export function computeBuffer(ref q: CommandQueue): Result<void, ResourceError> {
	if (!q.drawn) { return Result.ok(null); }
	try nextBuffer(q);
	q.drawn = false;
	return closeAhead(q);
}

export function recordAhead(q: CommandQueue): void { vulkanRecordInto(q.ahead, q.transfer); }

export function closeAhead(ref q: CommandQueue): Result<void, ResourceError> {
	const ended = checked(vulkanCommandsEnd(q.ahead));
	q.closed.push(q.ahead);
	q.ahead = 0;
	vulkanRecordInto(q.commands, q.transfer);
	return ended;
}

export function keepFramebuffer(ref q: CommandQueue, framebuffer: uint64): void {
	q.framebuffers.push(framebuffer);
}
