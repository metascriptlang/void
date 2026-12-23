import { dx12DescriptorHeapCreate, dx12DescriptorsCopy, dx12Release } from "../d3d12.h";
import { FrameRing, NativeError, checked, retire } from "../frame.ms";

export enum DescriptorHeapType {
	View,
	Sampler,
	RenderTarget,
	DepthStencil,
}

export struct DescriptorHeap {
	heapType: DescriptorHeapType;
	native: uint64;
	start: uint64;
	gpu: uint64;
	increment: uint32;
	capacity: int32;
}

export struct FreeListHeap {
	heap: DescriptorHeap;
	free: Vec<int32>;
}

export struct ScratchHeap {
	heap: DescriptorHeap;
	cursor: int32;
}

export const NO_HEAP: DescriptorHeap = {
	heapType: DescriptorHeapType.View,
	native: 0,
	start: 0,
	gpu: 0,
	increment: 0,
	capacity: 0,
};

export function descriptorHeap(
	device: uint64,
	heapType: DescriptorHeapType,
	capacity: int32,
	visible: boolean,
): Result<DescriptorHeap, NativeError> {
	let native: uint64 = 0;
	let start: uint64 = 0;
	let gpu: uint64 = 0;
	let increment: uint32 = 0;
	try checked(dx12DescriptorHeapCreate(
		device,
		heapType as int32,
		capacity as uint32,
		visible ? 1 : 0,
		native,
		start,
		gpu,
		increment,
	));
	return Result.ok({
		heapType: heapType,
		native: native,
		start: start,
		gpu: gpu,
		increment: increment,
		capacity: capacity,
	});
}

@inline export function handleAt(this heap: DescriptorHeap, index: int32): uint64 {
	return heap.start + (index as uint64) * (heap.increment as uint64);
}

export function grownCopy(
	device: uint64,
	heap: DescriptorHeap,
	kept: int32,
): Result<DescriptorHeap, NativeError> {
	const grown = try descriptorHeap(device, heap.heapType, (heap.capacity * 3) >> 1, false);
	try checked(dx12DescriptorsCopy(
		device,
		kept as uint32,
		grown.start,
		heap.start,
		heap.heapType as int32,
	));
	dx12Release(heap.native);
	return Result.ok(grown);
}

export function closedFreeList(): FreeListHeap {
	return { heap: NO_HEAP, free: [] };
}

export function openFreeList(
	device: uint64,
	heapType: DescriptorHeapType,
	capacity: int32,
): Result<FreeListHeap, NativeError> {
	let list = closedFreeList();
	list.heap = try descriptorHeap(device, heapType, capacity, false);
	freeFrom(list, 0);
	return Result.ok(list);
}

function freeFrom(ref list: FreeListHeap, first: int32): void {
	for (let i = list.heap.capacity - 1; i >= first; i--) { list.free.push(i); }
}

export function allocateIn(device: uint64, ref list: FreeListHeap): Result<int32, NativeError> {
	if (list.free.length == 0) {
		const previous = list.heap.capacity;
		list.heap = try grownCopy(device, list.heap, previous);
		freeFrom(list, previous);
	}
	const index = list.free[list.free.length - 1];
	list.free.pop();
	return Result.ok(index);
}

export function closedScratch(): ScratchHeap {
	return { heap: NO_HEAP, cursor: 0 };
}

export function openScratch(
	device: uint64,
	heapType: DescriptorHeapType,
	capacity: int32,
): Result<ScratchHeap, NativeError> {
	const heap = try descriptorHeap(device, heapType, capacity, false);
	return Result.ok({ heap: heap, cursor: 0 });
}

export function scratchHandle(
	device: uint64,
	ref ring: FrameRing,
	ref scratch: ScratchHeap,
): Result<uint64, NativeError> {
	const heap = scratch.heap;
	if (scratch.cursor == heap.capacity) {
		retire(ring, heap.native);
		scratch.heap = try descriptorHeap(device, heap.heapType, (heap.capacity * 3) >> 1, false);
		scratch.cursor = 0;
	}
	const index = scratch.cursor;
	scratch.cursor += 1;
	return Result.ok(scratch.heap.handleAt(index));
}
