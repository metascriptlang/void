import {
	dx12CopyBufferRegion,
	dx12MemoryRead,
	dx12MemoryWrite,
	dx12MemoryZero,
	dx12QueryResolve,
	dx12ResourceAddress,
	dx12ResourceMap,
	dx12ResourceUnmap,
} from "../d3d12.h";
import { has } from "../conv.ms";
import { FrameRing, NativeError, checked, stop } from "../frame.ms";
import {
	HeapType,
	alignUp,
	allocateBuffer,
	releaseAfterUse,
	releaseNow,
} from "../memory.ms";
import {
	STATE_COMMON,
	STATE_COPY_DEST,
	STATE_COPY_SOURCE,
	STATE_GENERIC_READ,
	Tracking,
	flushTransitions,
	track,
	transition,
	untrack,
} from "../tracker.ms";
import { GPUBuffer, GPUBufferDescriptor, GPUBufferUsage } from "../../types.ms";
import { bufferRecords, put, slotOf, vacate } from "../../pool.ms";
import { NO_TRACKING, Resources, frameBase } from "./state.ms";
import { UPLOAD_ALIGNMENT, upload } from "./upload.ms";

@include("d3d12.h");
extern const CONSTANT_BUFFER_ALIGNMENT: uint64
	from "D3D12_CONSTANT_BUFFER_DATA_PLACEMENT_ALIGNMENT";

function heapOf(usage: int32): HeapType {
	if (has(usage, GPUBufferUsage.MAP_READ as int32)) { return HeapType.Readback; }
	if (has(usage, GPUBufferUsage.MAP_WRITE as int32)) { return HeapType.Upload; }
	return HeapType.Default;
}

function initialState(heap: HeapType): uint32 {
	return match (heap) {
		HeapType.Default => STATE_COMMON,
		HeapType.Upload => STATE_GENERIC_READ,
		HeapType.Readback => STATE_COPY_DEST,
	};
}

// A transient buffer read in place by draws gets one upload-heap copy per frame slot, so
// writeBuffer is a memcpy with no copy and no barrier inside the pass (Heaps DX12Driver
// BufferAllocator).
function rotates(descriptor: GPUBufferDescriptor): boolean {
	const usage = descriptor.usage;
	return descriptor.transient &&
		heapOf(usage) == HeapType.Default &&
		has(usage, GPUBufferUsage.COPY_DST as int32) &&
		!has(usage, GPUBufferUsage.STORAGE as int32) &&
		!has(usage, GPUBufferUsage.QUERY_RESOLVE as int32);
}

function zeroBuffer(
	ref r: Resources,
	ring: FrameRing,
	id: uint32,
	bytes: uint64,
): Result<void, NativeError> {
	const staged = try upload(r, ring.slot(), bytes, UPLOAD_ALIGNMENT);
	try checked(dx12MemoryZero(staged.pointer, bytes));
	useBuffer(r, id, slotOf(id), STATE_COPY_DEST);
	return copyRegion(r, ring, slotOf(id), 0, staged.native, staged.offset, bytes);
}

export function createBuffer(
	ref r: Resources,
	ring: FrameRing,
	id: uint32,
	descriptor: GPUBufferDescriptor,
): Result<void, NativeError> {
	const frames = ring.allocators.length as uint64;
	const size = has(descriptor.usage, GPUBufferUsage.UNIFORM as int32)
		? alignUp(descriptor.size as uint64, CONSTANT_BUFFER_ALIGNMENT)
		: descriptor.size as uint64;
	if (rotates(descriptor)) {
		const slice = alignUp(size, CONSTANT_BUFFER_ALIGNMENT);
		const ringed = try allocateBuffer(
			r.memory,
			slice * frames,
			HeapType.Upload,
			STATE_GENERIC_READ,
			false,
			true,
		);
		let base: uint64 = 0;
		let pointer: uint64 = 0;
		const mapped = checked(dx12ResourceMap(ringed.native, 0, 0, pointer));
		if (!mapped.ok) {
			releaseNow(r.memory, ringed.native, ringed.placement);
			return mapped;
		}
		try checked(dx12ResourceAddress(ringed.native, base));
		put(r.buffers, id, {
			native: ringed.native,
			placement: ringed.placement,
			address: base,
			heap: HeapType.Upload,
			tracked: NO_TRACKING,
			lastUse: 0,
			slice: slice,
			pointer: pointer,
		});
		return Result.ok(null);
	}
	const heap = heapOf(descriptor.usage);
	const unordered = heap == HeapType.Default && (
		has(descriptor.usage, GPUBufferUsage.STORAGE as int32) ||
		has(descriptor.usage, GPUBufferUsage.QUERY_RESOLVE as int32)
	);
	const state = initialState(heap);
	const made = try allocateBuffer(
		r.memory,
		size,
		heap,
		state,
		unordered,
		heap == HeapType.Default,
	);
	const native = made.native;
	let address: uint64 = 0;
	try checked(dx12ResourceAddress(native, address));
	const tracked = heap == HeapType.Default
		? track(r.tracker, native, state, Tracking.Buffer)
		: NO_TRACKING;
	put(r.buffers, id, {
		native: native,
		placement: made.placement,
		address: address,
		heap: heap,
		tracked: tracked,
		lastUse: 0,
		slice: 0,
		pointer: 0,
	});
	if (made.holdsOldBytes) { return zeroBuffer(r, ring, id, size); }
	return Result.ok(null);
}

export function destroyBuffer(ref r: Resources, ref ring: FrameRing, id: uint32): void {
	const index = bufferRecords.slotIndex(id);
	releaseAfterUse(r.memory, ring, r.buffers[index].native, r.buffers[index].placement);
	if (r.buffers[index].tracked != NO_TRACKING) { untrack(r.tracker, r.buffers[index].tracked); }
	vacate(r.buffers, id);
}

export function useBuffer(ref r: Resources, id: uint32, index: int32, state: uint32): void {
	const buffer = r.buffers[index];
	if (buffer.tracked != NO_TRACKING) {
		transition(r.tracker, buffer.tracked, state);
		return;
	}
	const fixed = initialState(buffer.heap);
	if ((fixed & state) != state) {
		stop(
			`GPUBuffer ${id} lives on heap type ${buffer.heap as int32} in state ${fixed} and ` +
				`cannot take state ${state}`,
		);
	}
}

function copyRegion(
	ref r: Resources,
	ring: FrameRing,
	target: int32,
	targetOffset: uint64,
	source: uint64,
	sourceOffset: uint64,
	bytes: uint64,
): Result<void, NativeError> {
	try checked(flushTransitions(r.tracker, ring.list));
	try checked(dx12CopyBufferRegion(
		ring.list,
		r.buffers[target].native,
		targetOffset,
		source,
		sourceOffset,
		bytes,
	));
	r.buffers[target].lastUse = ring.recording();
	return Result.ok(null);
}

export function copyBufferToBuffer(
	ref r: Resources,
	ring: FrameRing,
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): Result<void, NativeError> {
	const from = bufferRecords.slotIndex(source.id);
	const target = bufferRecords.slotIndex(destination.id);
	useBuffer(r, source.id, from, STATE_COPY_SOURCE);
	useBuffer(r, destination.id, target, STATE_COPY_DEST);
	try copyRegion(
		r,
		ring,
		target,
		destinationOffset as uint64,
		r.buffers[from].native,
		r.buffers[from].frameBase(ring) + (sourceOffset as uint64),
		size as uint64,
	);
	r.buffers[from].lastUse = ring.recording();
	return Result.ok(null);
}

export function resolveQueries(
	ref r: Resources,
	ring: FrameRing,
	heap: uint64,
	kind: int32,
	first: int32,
	count: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): Result<void, NativeError> {
	const target = bufferRecords.slotIndex(destination.id);
	useBuffer(r, destination.id, target, STATE_COPY_DEST);
	try checked(flushTransitions(r.tracker, ring.list));
	try checked(dx12QueryResolve(
		ring.list,
		heap,
		kind,
		first as uint32,
		count as uint32,
		r.buffers[target].native,
		destinationOffset as uint64,
	));
	r.buffers[target].lastUse = ring.recording();
	return Result.ok(null);
}

export function writeBuffer<T>(
	ref r: Resources,
	ring: FrameRing,
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): Result<void, NativeError> {
	const target = bufferRecords.slotIndex(buffer.id);
	const bytes = (data.length as uint64) * (sizeof T as uint64);
	const native = r.buffers[target];
	if (native.slice != 0) {
		return checked(dx12MemoryWrite(
			native.pointer + native.frameBase(ring) + (offset as uint64),
			data[0],
			bytes,
		));
	}
	const staged = try upload(r, ring.slot(), bytes, UPLOAD_ALIGNMENT);
	try checked(dx12MemoryWrite(staged.pointer, data[0], bytes));
	useBuffer(r, buffer.id, target, STATE_COPY_DEST);
	return copyRegion(r, ring, target, offset as uint64, staged.native, staged.offset, bytes);
}

export function readMapped(
	r: Resources,
	buffer: GPUBuffer,
	offset: int64,
	size: int64,
): Result<Vec<uint8>, NativeError> {
	const native = r.buffers[bufferRecords.slotIndex(buffer.id)].native;
	let pointer: uint64 = 0;
	try checked(dx12ResourceMap(native, offset as uint64, (offset + size) as uint64, pointer));
	let bytes: Vec<uint8> = new Array(size);
	try checked(dx12MemoryRead(pointer + (offset as uint64), bytes[0], size as uint64));
	try checked(dx12ResourceUnmap(native, 0, 0));
	return Result.ok(bytes);
}

export function writeMapped<T>(
	r: Resources,
	buffer: GPUBuffer,
	offset: int64,
	data: Readonly<Span<T>>,
): Result<void, NativeError> {
	const native = r.buffers[bufferRecords.slotIndex(buffer.id)].native;
	const bytes = (data.length as uint64) * (sizeof T as uint64);
	let pointer: uint64 = 0;
	try checked(dx12ResourceMap(native, 0, 0, pointer));
	try checked(dx12MemoryWrite(pointer + (offset as uint64), data[0], bytes));
	return checked(dx12ResourceUnmap(native, offset as uint64, (offset as uint64) + bytes));
}
