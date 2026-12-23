import { dx12DescriptorHeapCreate, dx12DescriptorsCopy, dx12Release } from "../d3d12.h";
import { NativeError, checked } from "../frame.ms";

export const HEAP_VIEWS: int32 = 0;
export const HEAP_SAMPLERS: int32 = 1;
export const HEAP_TARGETS: int32 = 2;
export const HEAP_DEPTHS: int32 = 3;

export struct DescriptorHeap {
	kind: int32;
	native: uint64;
	start: uint64;
	gpu: uint64;
	increment: uint32;
	capacity: int32;
}

export const NO_HEAP: DescriptorHeap = { kind: 0, native: 0, start: 0, gpu: 0, increment: 0, capacity: 0 };

export function descriptorHeap(device: uint64, kind: int32, capacity: int32, visible: boolean): Result<DescriptorHeap, NativeError> {
	let native: uint64 = 0;
	let start: uint64 = 0;
	let gpu: uint64 = 0;
	let increment: uint32 = 0;
	try checked(dx12DescriptorHeapCreate(device, kind, capacity as uint32, visible ? 1 : 0, native, start, gpu, increment));
	return Result.ok({ kind: kind, native: native, start: start, gpu: gpu, increment: increment, capacity: capacity });
}

@inline export function handleAt(heap: DescriptorHeap, index: int32): uint64 {
	return heap.start + (index as uint64) * (heap.increment as uint64);
}

export function grownCopy(device: uint64, heap: DescriptorHeap, kept: int32): Result<DescriptorHeap, NativeError> {
	const grown = try descriptorHeap(device, heap.kind, (heap.capacity * 3) >> 1, false);
	try checked(dx12DescriptorsCopy(device, kept as uint32, grown.start, heap.start, heap.kind));
	dx12Release(heap.native);
	return Result.ok(grown);
}

export function freeAll(heap: DescriptorHeap, from: int32, ref free: Vec<int32>): void {
	for (let i = heap.capacity - 1; i >= from; i--) { free.push(i); }
}

export function allocateIn(device: uint64, ref heap: DescriptorHeap, ref free: Vec<int32>): Result<int32, NativeError> {
	if (free.length == 0) {
		const previous = heap.capacity;
		heap = try grownCopy(device, heap, previous);
		freeAll(heap, previous, free);
	}
	const index = free[free.length - 1];
	free.pop();
	return Result.ok(index);
}
