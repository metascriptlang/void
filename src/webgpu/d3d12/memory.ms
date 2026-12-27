import { dx12BufferCreate, dx12HeapCreate, dx12Release, dx12TextureAllocationInfo, dx12TextureCreate } from "./d3d12.h";
import { FrameRing, NativeError, checked, recording, retire, stop } from "./frame.ms";
import { NO_NODE, OffsetAllocator, offsetAllocate, offsetFree, sized } from "../vulkan/memory.ms";

export const HEAP_BYTES: uint64 = 4 * 1024 * 1024;
@include("d3d12.h");
extern const ALLOW_ONLY_BUFFERS: uint32 from "D3D12_HEAP_FLAG_ALLOW_ONLY_BUFFERS";
extern const ALLOW_ONLY_NON_RT_DS_TEXTURES: uint32
	from "D3D12_HEAP_FLAG_ALLOW_ONLY_NON_RT_DS_TEXTURES";
const PLACEMENT_ALIGNMENT: uint64 = 64 * 1024;
const HEAP_RANGES: uint32 = 2 * ((HEAP_BYTES / PLACEMENT_ALIGNMENT) as uint32);
const NOT_PLACED: int32 = -1;

struct Heap {
	native: uint64;
	offsets: OffsetAllocator;
	everUsed: uint64;
}

export enum HeapType {
	Default = 1,
	Upload = 2,
	Readback = 3,
}

export enum HeapKind {
	Buffers,
	UploadBuffers,
	Textures,
}

struct HeapList {
	kind: HeapKind;
	heapType: HeapType;
	heapFlags: uint32;
	heaps: Vec<Heap>;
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
	memory.lists = [
		{
			kind: HeapKind.Buffers,
			heapType: HeapType.Default,
			heapFlags: ALLOW_ONLY_BUFFERS,
			heaps: [],
		},
		{
			kind: HeapKind.UploadBuffers,
			heapType: HeapType.Upload,
			heapFlags: ALLOW_ONLY_BUFFERS,
			heaps: [],
		},
		{
			kind: HeapKind.Textures,
			heapType: HeapType.Default,
			heapFlags: ALLOW_ONLY_NON_RT_DS_TEXTURES,
			heaps: [],
		},
	];
	return memory;
}

function listOf(this m: Memory, kind: HeapKind): int32 {
	for (let i: int32 = 0; i < m.lists.length; i++) {
		if (m.lists[i].kind == kind) { return i; }
	}
	stop(`heap kind ${kind.toString()} asked of a memory that no device opened`);
}

function bufferKind(heapType: HeapType): HeapKind | null {
	return match (heapType) {
		HeapType.Default => HeapKind.Buffers,
		HeapType.Upload => HeapKind.UploadBuffers,
		HeapType.Readback => null,
	};
}

@inline export function alignUp(value: uint64, alignment: uint64): uint64 {
	return (value + alignment - 1) / alignment * alignment;
}

function reserve(ref m: Memory, list: int32, bytes: uint64): Result<Placement, NativeError> {
	for (let i: int32 = 0; i < m.lists[list].heaps.length; i++) {
		const range = offsetAllocate(m.lists[list].heaps[i].offsets, bytes as uint32);
		if (range.ok) { return Result.ok({ list: list, heap: i, node: range.value.node }); }
	}
	let native: uint64 = 0;
	try checked(dx12HeapCreate(
		m.device,
		HEAP_BYTES,
		m.lists[list].heapType as int32,
		m.lists[list].heapFlags,
		native,
	));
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

function committed(
	m: Memory,
	size: uint64,
	heapType: HeapType,
	state: uint32,
	unordered: boolean,
): Result<Allocation, NativeError> {
	let native: uint64 = 0;
	try checked(dx12BufferCreate(
		m.device,
		0,
		0,
		size,
		heapType as int32,
		state,
		unordered ? 1 : 0,
		native,
	));
	return Result.ok({ native: native, placement: COMMITTED, holdsOldBytes: false });
}

export function allocateBuffer(
	ref m: Memory,
	size: uint64,
	heapType: HeapType,
	state: uint32,
	unordered: boolean,
	pooled: boolean,
): Result<Allocation, NativeError> {
	const bytes = alignUp(size, PLACEMENT_ALIGNMENT);
	const kind = bufferKind(heapType);
	if (!pooled || kind === null || bytes == 0 || bytes > HEAP_BYTES) {
		return committed(m, size, heapType, state, unordered);
	}
	const placement = try reserve(m, m.listOf(kind), bytes);
	let native: uint64 = 0;
	const created = checked(dx12BufferCreate(
		m.device,
		m.heapOf(placement),
		m.offsetOf(placement),
		size,
		heapType as int32,
		state,
		unordered ? 1 : 0,
		native,
	));
	if (!created.ok) {
		unreserve(m, placement);
		return Result.err(created.error);
	}
	return Result.ok({ native: native, placement: placement, holdsOldBytes: markUsed(m, placement, bytes) });
}

export function allocateTexture(
	ref m: Memory,
	volume: boolean,
	width: uint32,
	height: uint32,
	depthOrArraySize: uint32,
	mipLevels: uint32,
	format: int32,
	sampleCount: uint32,
	flags: uint32,
	pooled: boolean,
): Result<Allocation, NativeError> {
	let native: uint64 = 0;
	if (pooled) {
		let size: uint64 = 0;
		let alignment: uint64 = 0;
		try checked(dx12TextureAllocationInfo(m.device, volume ? 1 : 0, width, height, depthOrArraySize, mipLevels, format, sampleCount, flags, size, alignment));
		const bytes = alignUp(size, PLACEMENT_ALIGNMENT);
		if (alignment <= PLACEMENT_ALIGNMENT && bytes <= HEAP_BYTES) {
			const placement = try reserve(m, m.listOf(HeapKind.Textures), bytes);
			const created = checked(dx12TextureCreate(
				m.device, m.heapOf(placement), m.offsetOf(placement),
				volume ? 1 : 0, width, height, depthOrArraySize, mipLevels, format, sampleCount, flags, native,
			));
			if (!created.ok) {
				unreserve(m, placement);
				return Result.err(created.error);
			}
			return Result.ok({ native: native, placement: placement, holdsOldBytes: markUsed(m, placement, bytes) });
		}
	}
	try checked(dx12TextureCreate(m.device, 0, 0, volume ? 1 : 0, width, height, depthOrArraySize, mipLevels, format, sampleCount, flags, native));
	return Result.ok({ native: native, placement: COMMITTED, holdsOldBytes: false });
}

function heapOf(this m: Memory, placement: Placement): uint64 {
	return m.lists[placement.list].heaps[placement.heap].native;
}

function offsetOf(this m: Memory, placement: Placement): uint64 {
	return m.lists[placement.list].heaps[placement.heap].offsets.nodes[placement.node].dataOffset as uint64;
}

function markUsed(ref m: Memory, placement: Placement, bytes: uint64): boolean {
	const usedBefore = m.lists[placement.list].heaps[placement.heap].everUsed;
	const offset = m.offsetOf(placement);
	m.lists[placement.list].heaps[placement.heap].everUsed = Math.max(usedBefore, offset + bytes);
	return offset < usedBefore;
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

export function heapCount(this m: Memory, kind: HeapKind): int32 {
	return m.lists[m.listOf(kind)].heaps.length as int32;
}

export function closeMemory(ref m: Memory): void {
	for (const list of m.lists) {
		for (const heap of list.heaps) { dx12Release(heap.native); }
	}
	m = closedMemory();
}
