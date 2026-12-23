import { vulkanRecordCount } from "../vulkan.h";
import { FrameTime, noFrameTime } from "../frameTime";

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

export struct Submission {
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

export function recorded(q: CommandQueue): boolean {
	return q.commands != 0 && vulkanRecordCount() != q.mark;
}

export function pending(q: CommandQueue): boolean {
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

export function closedBuffers(q: CommandQueue): int32 { return q.closed.length as int32; }
