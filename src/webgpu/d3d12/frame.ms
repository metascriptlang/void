import {
	dx12AllocatorCreate,
	dx12AllocatorReset,
	dx12Error,
	dx12EventClose,
	dx12FenceCompleted,
	dx12FenceCreate,
	dx12FenceWait,
	dx12ListClose,
	dx12ListCreate,
	dx12ListReset,
	dx12QueueSignal,
	dx12Release,
	dx12SubmitClose,
	dx12SubmitDrain,
	dx12SubmitExecute,
	dx12SubmitOpen,
} from "./d3d12.h";
import { stopIn } from "../types/stop.ms";
import { StateTracker, decay, flushTransitions } from "./tracker.ms";

@passL("-ld3d12");
@passL("-ldxgi");
@passL("-ldxguid");

export const FRAME_LATENCY: uint32 = 2;
// One slot more than the swapchain lets the CPU run ahead, so reopening a slot after a submit finds its frame
// finished; with FRAME_LATENCY slots every submit waited on the previous frame's GPU work (~0.3 ms a 2D frame on d87).
export const FRAMES_IN_FLIGHT: int32 = (FRAME_LATENCY as int32) + 1;
export const DX12_OK: int32 = 0;
const DX12_OUT_OF_MEMORY: int32 = -4;
const DX12_DEVICE_REMOVED: int32 = -5;

export enum NativeError {
	OutOfMemory,
	DeviceRemoved,
}

export struct Retired {
	serial: uint64;
	native: uint64;
}

export struct FrameRing {
	queue: uint64;
	fence: uint64;
	event: uint64;
	list: uint64;
	lists: Vec<uint64>;
	allocators: Vec<uint64>;
	serials: Vec<uint64>;
	next: uint64;
	submitted: uint64;
	executed: uint64;
	completed: uint64;
	retired: Vec<Retired>;
	frames: uint64;
	submitFailed: uint64;
}

@noinline export function stop(message: string): never {
	stopIn("d3d12", message);
}

@noinline export function stopOnNative(): never {
	stop(dx12Error() as string);
}

export function failure(code: int32): NativeError {
	if (code == DX12_OUT_OF_MEMORY) { return NativeError.OutOfMemory; }
	if (code == DX12_DEVICE_REMOVED) { return NativeError.DeviceRemoved; }
	stopOnNative();
}

export function checked(code: int32): Result<void, NativeError> {
	if (code != DX12_OK) { return Result.err(failure(code)); }
	return Result.ok(null);
}

export function checkedFor(code: int32, what: string): Result<void, NativeError> {
	if (code == DX12_OK) { return Result.ok(null); }
	if (code == DX12_OUT_OF_MEMORY || code == DX12_DEVICE_REMOVED) { return Result.err(failure(code)); }
	stop(`${dx12Error() as string} for ${what}`);
}

export function closedFrames(): FrameRing {
	return {
		queue: 0, fence: 0, event: 0, list: 0, lists: [], allocators: [], serials: [],
		next: 0, submitted: 0, executed: 0, completed: 0, retired: [], frames: 0, submitFailed: 0,
	};
}

export function slot(this ring: FrameRing): int32 {
	return (ring.next % (ring.allocators.length as uint64)) as int32;
}

// Counts the caller's submits only, not the extra ones mapAsync and resolveQuerySet make mid-frame, so a
// frame keeps one slot; once the frame `count` later reuses it, the ring has waited for that frame's work.
export function frameSlot(this ring: FrameRing): int32 {
	return (ring.frames % (ring.allocators.length as uint64)) as int32;
}

export function openFrames(device: uint64, queue: uint64, count: int32): Result<FrameRing, NativeError> {
	let ring = closedFrames();
	ring.queue = queue;
	const made = makeFrames(ring, device, count);
	if (!made.ok) {
		releaseFrames(ring);
		return Result.err(made.error);
	}
	return Result.ok(ring);
}

function makeFrames(ref ring: FrameRing, device: uint64, count: int32): Result<void, NativeError> {
	let fence: uint64 = 0;
	let event: uint64 = 0;
	try checked(dx12FenceCreate(device, fence, event));
	ring.fence = fence;
	ring.event = event;
	let submitFailed: uint64 = 0;
	try checked(dx12SubmitOpen(fence, submitFailed));
	ring.submitFailed = submitFailed;
	for (let i: int32 = 0; i < count; i++) {
		let allocator: uint64 = 0;
		try checked(dx12AllocatorCreate(device, allocator));
		ring.allocators.push(allocator);
		ring.serials.push(0);
		let list: uint64 = 0;
		try checked(dx12ListCreate(device, allocator, list));
		ring.lists.push(list);
		if (i > 0) { try checked(dx12ListClose(list)); }
	}
	ring.list = ring.lists[0];
	return Result.ok(null);
}

export function submit(ref ring: FrameRing, ref tracker: StateTracker): Result<uint64, NativeError> {
	try checked(flushTransitions(tracker, ring.list));
	try checked(dx12ListClose(ring.list));
	const serial = ring.submitted + 1;
	try checked(dx12SubmitExecute(ring.queue, ring.list, ring.fence, serial));
	decay(tracker);
	ring.submitted = serial;
	ring.executed = ring.allocators[ring.slot()];
	ring.serials[ring.slot()] = serial;
	ring.next += 1;
	try reopen(ring);
	return Result.ok(serial);
}

function reopen(ref ring: FrameRing): Result<void, NativeError> {
	const s = ring.slot();
	const waited = checked(dx12FenceWait(ring.fence, ring.event, ring.serials[s]));
	if (!waited.ok) {
		if (waited.error != NativeError.DeviceRemoved) { return waited; }
		// A removed device completes every fence value (ID3D12Fence::GetCompletedValue returns UINT64_MAX),
		// so this slot's list may still wait to execute: drain before resetting it.
		const drained = drainSubmits();
		if (!drained.ok && drained.error != NativeError.DeviceRemoved) { return drained; }
	}
	ring.list = ring.lists[s];
	try checked(dx12AllocatorReset(ring.allocators[s]));
	try checked(dx12ListReset(ring.list, ring.allocators[s]));
	if (!waited.ok) { return waited; }
	try collect(ring);
	return Result.ok(null);
}

export function drainSubmits(): Result<void, NativeError> {
	return checked(dx12SubmitDrain());
}

export function recording(this ring: FrameRing): uint64 { return ring.submitted + 1; }

export function retire(ref ring: FrameRing, native: uint64): void {
	ring.retired.push({ serial: ring.recording(), native: native });
}

export function collect(ref ring: FrameRing): Result<uint64, NativeError> {
	let completed: uint64 = 0;
	try checked(dx12FenceCompleted(ring.fence, completed));
	let kept: Vec<Retired> = [];
	for (const retired of ring.retired) {
		if (retired.serial > completed) {
			kept.push(retired);
		} else {
			dx12Release(retired.native);
		}
	}
	ring.retired = kept;
	ring.completed = completed;
	return Result.ok(completed);
}

export function waitSerial(ref ring: FrameRing, serial: uint64): Result<uint64, NativeError> {
	try checked(dx12FenceWait(ring.fence, ring.event, serial));
	return collect(ring);
}

export function waitIdle(ref ring: FrameRing, device: uint64): Result<uint64, NativeError> {
	let fence: uint64 = 0;
	let event: uint64 = 0;
	try checked(dx12FenceCreate(device, fence, event));
	let waited = checked(dx12QueueSignal(ring.queue, fence, 1));
	if (waited.ok) { waited = checked(dx12FenceWait(fence, event, 1)); }
	const closed = checked(dx12EventClose(event));
	dx12Release(fence);
	if (!waited.ok) { return Result.err(waited.error); }
	if (!closed.ok) { return Result.err(closed.error); }
	return collect(ring);
}

export function closeFrames(ref ring: FrameRing, device: uint64): Result<void, NativeError> {
	if (ring.fence == 0) { return Result.ok(null); }
	const idle = waitIdle(ring, device);
	releaseFrames(ring);
	if (!idle.ok) { return Result.err(idle.error); }
	return Result.ok(null);
}

function releaseFrames(ref ring: FrameRing): void {
	if (dx12SubmitClose() != DX12_OK) { stopOnNative(); }
	for (const retired of ring.retired) { dx12Release(retired.native); }
	for (const list of ring.lists) { dx12Release(list); }
	for (const allocator of ring.allocators) { dx12Release(allocator); }
	dx12Release(ring.fence);
	if (ring.event != 0 && dx12EventClose(ring.event) != DX12_OK) { stopOnNative(); }
	ring = closedFrames();
}
