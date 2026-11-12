import { dx12BufferCreate, dx12BufferHeapCreate, dx12Release } from "./d3d12.h";
import { FrameRing, NativeError, checked, recording, retire, stop } from "./frame.ms";
import { NO_NODE, OffsetAllocator, offsetAllocate, offsetFree, sized } from "../vulkan/memory.ms";

export const HEAP_DEFAULT: int32 = 1;
export const HEAP_UPLOAD: int32 = 2;
export const HEAP_READBACK: int32 = 3;
export const HEAP_BYTES: uint64 = 4 * 1024 * 1024;
const PLACEMENT_ALIGNMENT: uint64 = 64 * 1024;
const HEAP_RANGES: uint32 = 2 * ((HEAP_BYTES / PLACEMENT_ALIGNMENT) as uint32);
const NOT_PLACED: int32 = -1;

struct BufferHeap {
	native: uint64;
	offsets: OffsetAllocator;
	everUsed: uint64;
}

struct HeapList {
	heapType: int32;
	heaps: Vec<BufferHeap>;
}

export struct Placement {
	list: int32;
	heap: int32;
	node: uint32;
}

export struct Allocation {
	native: uint64;
	placement: Placement;
	holdsOldBytes: boolean;
}

struct FreedPlacement {
	serial: uint64;
	placement: Placement;
}

export struct Memory {
	device: uint64;
	lists: Vec<HeapList>;
	freed: Vec<FreedPlacement>;
}

export const COMMITTED: Placement = { list: NOT_PLACED, heap: 0, node: NO_NODE };

export function closedMemory(): Memory {
	return { device: 0, lists: [], freed: [] };
}

export function openMemory(device: uint64): Memory {
	let memory = closedMemory();
	memory.device = device;
	memory.lists = [{ heapType: HEAP_DEFAULT, heaps: [] }, { heapType: HEAP_UPLOAD, heaps: [] }];
	return memory;
}

function listOf(this m: Memory, heapType: int32): int32 {
	for (let i: int32 = 0; i < m.lists.length; i++) {
		if (m.lists[i].heapType == heapType) { return i; }
	}
	return NOT_PLACED;
}

function alignUp(value: uint64, alignment: uint64): uint64 {
	return (value + alignment - 1) / alignment * alignment;
}

function reserve(ref m: Memory, list: int32, bytes: uint64): Result<Placement, NativeError> {
	for (let i: int32 = 0; i < m.lists[list].heaps.length; i++) {
		const range = offsetAllocate(m.lists[list].heaps[i].offsets, bytes as uint32);
		if (range.ok) { return Result.ok({ list: list, heap: i, node: range.value.node }); }
	}
	let native: uint64 = 0;
	try checked(dx12BufferHeapCreate(m.device, HEAP_BYTES, m.lists[list].heapType, native));
	let offsets = OffsetAllocator.sized(HEAP_BYTES as uint32, HEAP_RANGES);
	const range = offsetAllocate(offsets, bytes as uint32);
	if (!range.ok) { stop(`a new ${HEAP_BYTES}-byte heap has no room for ${bytes} bytes`); }
	m.lists[list].heaps.push({ native: native, offsets: offsets, everUsed: 0 });
	return Result.ok({ list: list, heap: (m.lists[list].heaps.length as int32) - 1, node: range.value.node });
}

function unreserve(ref m: Memory, placement: Placement): void {
	const freed = offsetFree(m.lists[placement.list].heaps[placement.heap].offsets, { offset: 0, node: placement.node });
	if (!freed.ok) { stop(`heap ${placement.heap} of list ${placement.list} gave back range ${placement.node} twice`); }
}

function committed(ref m: Memory, size: uint64, heapType: int32, state: uint32, unordered: boolean): Result<Allocation, NativeError> {
	let native: uint64 = 0;
	try checked(dx12BufferCreate(m.device, 0, 0, size, heapType, state, unordered ? 1 : 0, native));
	return Result.ok({ native: native, placement: COMMITTED, holdsOldBytes: false });
}

export function allocateBuffer(
	ref m: Memory,
	size: uint64,
	heapType: int32,
	state: uint32,
	unordered: boolean,
	pooled: boolean,
): Result<Allocation, NativeError> {
	const bytes = alignUp(size, PLACEMENT_ALIGNMENT);
	const list = m.listOf(heapType);
	if (!pooled || list == NOT_PLACED || bytes == 0 || bytes > HEAP_BYTES) {
		return committed(m, size, heapType, state, unordered);
	}
	const placement = try reserve(m, list, bytes);
	const heapNative = m.lists[list].heaps[placement.heap].native;
	const usedBefore = m.lists[list].heaps[placement.heap].everUsed;
	const offset = m.lists[list].heaps[placement.heap].offsets.nodes[placement.node].dataOffset as uint64;
	let native: uint64 = 0;
	const created = checked(dx12BufferCreate(m.device, heapNative, offset, size, heapType, state, unordered ? 1 : 0, native));
	if (!created.ok) {
		unreserve(m, placement);
		return Result.err(created.error);
	}
	m.lists[list].heaps[placement.heap].everUsed = Math.max(usedBefore, offset + bytes);
	return Result.ok({ native: native, placement: placement, holdsOldBytes: offset < usedBefore });
}

export function releaseAfterUse(ref m: Memory, ref ring: FrameRing, native: uint64, placement: Placement): void {
	retire(ring, native);
	if (placement.list != NOT_PLACED) { m.freed.push({ serial: ring.recording(), placement: placement }); }
}

export function releaseNow(ref m: Memory, native: uint64, placement: Placement): void {
	dx12Release(native);
	if (placement.list != NOT_PLACED) { unreserve(m, placement); }
}

export function reclaimMemory(ref m: Memory, completed: uint64): void {
	if (m.freed.length == 0) { return; }
	let kept: Vec<FreedPlacement> = [];
	for (const freed of m.freed) {
		if (freed.serial > completed) {
			kept.push(freed);
		} else {
			unreserve(m, freed.placement);
		}
	}
	m.freed = kept;
}

export function heapCount(this m: Memory, heapType: int32): int32 {
	return m.lists[m.listOf(heapType)].heaps.length as int32;
}

export function closeMemory(ref m: Memory): void {
	for (const list of m.lists) {
		for (const heap of list.heaps) { dx12Release(heap.native); }
	}
	m = closedMemory();
}
