import { dx12Release } from "../d3d12.h";
import { FrameRing, NativeError, retire, stop } from "../frame.ms";
import { DescriptorHeap, DescriptorHeapType, NO_HEAP, descriptorHeap } from "./heap.ms";

export const VISIBLE_VIEW_MINIMUM: int32 = 4096;
export const VISIBLE_VIEW_MAXIMUM: int32 = 1000000;
export const VISIBLE_SAMPLER_MINIMUM: int32 = 256;
export const VISIBLE_SAMPLER_MAXIMUM: int32 = 2048;
export const RING_FULL: int32 = -1;

struct RingRequest {
	serial: uint64;
	end: int32;
	size: int32;
}

export struct DescriptorRing {
	capacity: int32;
	start: int32;
	end: int32;
	used: int32;
	inFlight: Vec<RingRequest>;
}

struct PooledHeap {
	lastUse: uint64;
	heap: DescriptorHeap;
}

export struct VisibleHeap {
	heap: DescriptorHeap;
	ring: DescriptorRing;
	generation: uint64;
	maximum: int32;
	pool: Vec<PooledHeap>;
}

export struct DescriptorStats {
	heapSwitches: int32;
	visibleHeapsMade: int32;
	tableCopies: int32;
	descriptorCopies: int32;
}

export function newRing(capacity: int32): DescriptorRing {
	return { capacity: capacity, start: 0, end: 0, used: 0, inFlight: [] };
}

export function allocate(ref ring: DescriptorRing, count: int32, serial: uint64): int32 {
	if (count > ring.capacity - ring.used) { return RING_FULL; }
	let first = RING_FULL;
	let size = count;
	if (ring.start <= ring.end) {
		if (ring.end + count <= ring.capacity) {
			first = ring.end;
		} else if (count <= ring.start) {
			first = 0;
			size = ring.capacity - ring.end + count;
		}
	} else if (ring.end + count <= ring.start) {
		first = ring.end;
	}
	if (first == RING_FULL) { return RING_FULL; }
	ring.end = first + count;
	ring.used += size;
	const last = (ring.inFlight.length as int32) - 1;
	if (last >= 0 && ring.inFlight[last].serial == serial) {
		ring.inFlight[last].end = ring.end;
		ring.inFlight[last].size += size;
	} else {
		ring.inFlight.push({ serial: serial, end: ring.end, size: size });
	}
	return first;
}

export function reclaim(ref ring: DescriptorRing, completed: uint64): void {
	let done: int32 = 0;
	while (done < ring.inFlight.length && ring.inFlight[done].serial <= completed) {
		ring.start = ring.inFlight[done].end;
		ring.used -= ring.inFlight[done].size;
		done += 1;
	}
	if (done > 0) { ring.inFlight.splice(0, done); }
}

export function closedVisible(): VisibleHeap {
	return { heap: NO_HEAP, ring: newRing(0), generation: 1, maximum: 0, pool: [] };
}

export function openVisible(
	device: uint64,
	heapType: DescriptorHeapType,
	minimum: int32,
	maximum: int32,
): Result<VisibleHeap, NativeError> {
	const heap = try descriptorHeap(device, heapType, minimum, true);
	return Result.ok({
		heap: heap,
		ring: newRing(minimum),
		generation: 1,
		maximum: maximum,
		pool: [],
	});
}

export function switchVisible(
	device: uint64,
	ref frames: FrameRing,
	ref visible: VisibleHeap,
	ref stats: DescriptorStats,
	needed: int32,
): Result<void, NativeError> {
	if (needed > visible.maximum) {
		stop(
			`one bind group needs ${needed} descriptors, over the ${visible.maximum} a ` +
				`shader-visible heap of type ${visible.heap.heapType as int32} holds`,
		);
	}
	let capacity = visible.heap.capacity * 2;
	if (capacity < needed) { capacity = needed; }
	if (capacity > visible.maximum) { capacity = visible.maximum; }
	let next = NO_HEAP;
	if (
		capacity == visible.maximum &&
		visible.pool.length > 0 &&
		visible.pool[0].lastUse <= frames.completed
	) {
		next = visible.pool[0].heap;
		visible.pool.splice(0, 1);
	} else {
		next = try descriptorHeap(device, visible.heap.heapType, capacity, true);
		stats.visibleHeapsMade += 1;
	}
	if (visible.heap.capacity == visible.maximum) {
		visible.pool.push({ lastUse: frames.recording(), heap: visible.heap });
	} else {
		retire(frames, visible.heap.native);
	}
	visible.heap = next;
	visible.ring = newRing(capacity);
	visible.generation += 1;
	return Result.ok(null);
}

export function releaseVisible(visible: VisibleHeap): void {
	dx12Release(visible.heap.native);
	for (const pooled of visible.pool) { dx12Release(pooled.heap.native); }
}
