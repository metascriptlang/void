import { MemoryError } from "./error";
import {
	DedicatedOwner,
	MemoryDevice,
	MemoryKind,
	MemoryProperty,
	selectMemoryType,
} from "./memoryType";
import {
	DEFAULT_MAX_ALLOCATIONS,
	NO_NODE,
	OffsetAllocation,
	OffsetAllocator,
	allocated,
	emptyOffsets,
	offsetAllocate,
	offsetFree,
	sized,
} from "./offsetAllocator";

export enum Tiling {
	Linear,
	Optimal,
}

export enum Dedication {
	None,
	Preferred,
	Required,
}

export const WHOLE_SIZE: uint64 = 0xFFFFFFFFFFFFFFFF;

const MEGABYTE: uint64 = 1024 * 1024;
const BLOCK_SIZE_STEP: uint64 = 4 * MEGABYTE;
const BLOCK_SIZE_MAX: uint64 = 256 * MEGABYTE;
const BLOCK_BYTES_PER_ALLOCATION: uint64 = BLOCK_SIZE_MAX / (DEFAULT_MAX_ALLOCATIONS as uint64);

const NO_OWNER: DedicatedOwner = { buffer: 0, image: 0 };

export struct AllocationSizes {
	deviceBlockSize: uint64;
	hostBlockSize: uint64;
}

export struct MappedRange {
	offset: uint64;
	size: uint64;
}

struct MemoryBlock {
	memory: uint64;
	mapped: uint64;
	size: uint64;
	dedicated: boolean;
	dedicatedAllocated: uint64;
	offsets: OffsetAllocator;
}

struct MemoryGroup {
	typeIndex: int32;
	tiling: Tiling;
	blocks: Vec<MemoryBlock>;
}

export struct MemoryAllocator {
	device: MemoryDevice;
	sizes: AllocationSizes;
	groups: Vec<MemoryGroup>;
	blockCount: uint32;
}

export struct MemoryRequest {
	size: uint64;
	alignment: uint64;
	typeBits: uint32;
	kind: MemoryKind;
	tiling: Tiling;
	dedication: Dedication;
	owner: DedicatedOwner;
}

export struct MemoryAllocation {
	memory: uint64;
	mapped: uint64;
	offset: uint64;
	size: uint64;
	typeIndex: int32;
	group: int32;
	slot: int32;
	node: uint32;
}

function clampBlockSize(size: uint64): uint64 {
	const clamped = Math.min(Math.max(size, BLOCK_SIZE_STEP), BLOCK_SIZE_MAX);
	if (clamped % BLOCK_SIZE_STEP == 0) { return clamped; }
	return BLOCK_SIZE_STEP * (clamped / BLOCK_SIZE_STEP + 1);
}

export function clamped(
	this typeof AllocationSizes,
	device: uint64,
	host: uint64,
): AllocationSizes {
	return { deviceBlockSize: clampBlockSize(device), hostBlockSize: clampBlockSize(host) };
}

export function forDevice(this typeof MemoryAllocator, device: MemoryDevice): MemoryAllocator {
	let groups: Vec<MemoryGroup> = [];
	for (let i: int32 = 0; i < device.types.length; i++) {
		groups.push({ typeIndex: i, tiling: Tiling.Linear, blocks: [] });
		groups.push({ typeIndex: i, tiling: Tiling.Optimal, blocks: [] });
	}
	return {
		device: device,
		// "picked by looking at memory usage of Android apps"
		// (ANGLE, vk_renderer.cpp:2965-2973 @dd43f14).
		sizes: AllocationSizes.clamped(8 * MEGABYTE, 8 * MEGABYTE),
		groups: groups,
		blockCount: 0,
	};
}

function blockSizeOf(this m: MemoryAllocator, typeIndex: int32): uint64 {
	const memoryType = m.device.types[typeIndex];
	const size = memoryType.properties.has(MemoryProperty.HostVisible)
		? m.sizes.hostBlockSize
		: m.sizes.deviceBlockSize;
	return Math.min(size, m.device.heapSizes[memoryType.heap]);
}

function emptyBlock(): MemoryBlock {
	return {
		memory: 0,
		mapped: 0,
		size: 0,
		dedicated: false,
		dedicatedAllocated: 0,
		offsets: emptyOffsets(),
	};
}

function addBlock(
	ref m: MemoryAllocator,
	group: int32,
	size: uint64,
	owner: DedicatedOwner,
	dedicated: boolean,
	replace: int32,
): Result<int32, MemoryError> {
	if (m.blockCount >= m.device.maxAllocationCount) {
		return Result.err(MemoryError.AllocationCountExceeded);
	}
	const typeIndex = m.groups[group].typeIndex;
	const map = m.device.types[typeIndex].properties.has(MemoryProperty.HostVisible);
	const opened = m.device.openBlock(typeIndex, size, owner, map);
	if (opened.memory == 0) { return Result.err(MemoryError.BlockAllocationFailed); }
	m.blockCount += 1;
	const block: MemoryBlock = {
		memory: opened.memory,
		mapped: opened.mapped,
		size: size,
		dedicated: dedicated,
		dedicatedAllocated: 0,
		offsets: dedicated
			? emptyOffsets()
			: OffsetAllocator.sized(size as uint32, (size / BLOCK_BYTES_PER_ALLOCATION) as uint32),
	};
	if (replace >= 0) {
		m.groups[group].blocks[replace] = block;
		return Result.ok(replace);
	}
	m.groups[group].blocks.push(block);
	return Result.ok(m.groups[group].blocks.length as int32 - 1);
}

function blockAllocate(
	ref block: MemoryBlock,
	size: uint64,
): Result<OffsetAllocation, MemoryError> {
	if (!block.dedicated) { return offsetAllocate(block.offsets, size as uint32); }
	if (block.dedicatedAllocated != 0 || block.size != size) {
		return Result.err(MemoryError.OutOfMemory);
	}
	block.dedicatedAllocated = size;
	return Result.ok({ offset: 0, node: NO_NODE });
}

@inline export function alignUp(value: uint64, alignment: uint64): uint64 {
	return (value + alignment - 1) / alignment * alignment;
}

function placed(
	this m: MemoryAllocator,
	group: int32,
	slot: int32,
	inBlock: OffsetAllocation,
	request: MemoryRequest,
	alignment: uint64,
): MemoryAllocation {
	return {
		memory: m.groups[group].blocks[slot].memory,
		mapped: m.groups[group].blocks[slot].mapped,
		offset: alignUp(inBlock.offset as uint64, alignment),
		size: request.size,
		typeIndex: m.groups[group].typeIndex,
		group: group,
		slot: slot,
		node: inBlock.node,
	};
}

function wantsDedicated(this m: MemoryAllocator, dedication: Dedication): boolean {
	return match (dedication) {
		Dedication.None => false,
		Dedication.Preferred => m.blockCount <= m.device.maxAllocationCount / 4 * 3,
		Dedication.Required => true,
	};
}

function closedSlot(this group: MemoryGroup): int32 {
	for (let i: int32 = 0; i < group.blocks.length; i++) {
		if (group.blocks[i].memory == 0) { return i; }
	}
	return -1;
}

function allocateDedicated(
	ref m: MemoryAllocator,
	group: int32,
	request: MemoryRequest,
): Result<MemoryAllocation, MemoryError> {
	const closed = m.groups[group].closedSlot();
	const slot = try addBlock(m, group, request.size, request.owner, true, closed);
	const whole = try blockAllocate(m.groups[group].blocks[slot], request.size);
	return Result.ok(m.placed(group, slot, whole, request, 1));
}

export function memoryAllocate(
	ref m: MemoryAllocator,
	request: MemoryRequest,
): Result<MemoryAllocation, MemoryError> {
	const typeIndex = try m.device.selectMemoryType(request.typeBits, request.kind);
	const group = typeIndex * 2 + (request.tiling as int32);
	const properties = m.device.types[typeIndex].properties;
	let alignment = Math.max(request.alignment, 1 as uint64);
	if (
		properties.has(MemoryProperty.HostVisible) && !properties.has(MemoryProperty.HostCoherent)
	) {
		alignment = Math.max(alignment, m.device.nonCoherentAtomSize);
	}

	const blockSize = m.blockSizeOf(typeIndex);
	const padded = request.size + alignment - 1;
	if (padded > blockSize / 2 || m.wantsDedicated(request.dedication)) {
		return allocateDedicated(m, group, request);
	}

	let opened = false;
	for (let i: int32 = 0; i < m.groups[group].blocks.length; i++) {
		if (m.groups[group].blocks[i].memory == 0 || m.groups[group].blocks[i].dedicated) {
			continue;
		}
		opened = true;
		const inBlock = blockAllocate(m.groups[group].blocks[i], padded);
		if (inBlock.ok) { return Result.ok(m.placed(group, i, inBlock.value, request, alignment)); }
	}
	const closed = m.groups[group].closedSlot();
	const slot = try addBlock(
		m,
		group,
		opened ? blockSize : blockSize / 2,
		NO_OWNER,
		false,
		closed,
	);
	const inBlock = try blockAllocate(m.groups[group].blocks[slot], padded);
	return Result.ok(m.placed(group, slot, inBlock, request, alignment));
}

function blockFree(ref block: MemoryBlock, node: uint32): Result<void, MemoryError> {
	if (!block.dedicated) { return offsetFree(block.offsets, { offset: 0, node: node }); }
	block.dedicatedAllocated = 0;
	return Result.ok(null);
}

function empty(this block: MemoryBlock): boolean {
	return block.dedicated ? block.dedicatedAllocated == 0 : block.offsets.allocated() == 0;
}

export function memoryFree(
	ref m: MemoryAllocator,
	allocation: MemoryAllocation,
): Result<void, MemoryError> {
	const group = allocation.group;
	const slot = allocation.slot;
	if (
		group < 0 ||
		group >= m.groups.length ||
		slot < 0 ||
		slot >= m.groups[group].blocks.length ||
		m.groups[group].blocks[slot].memory != allocation.memory ||
		allocation.memory == 0
	) {
		return Result.err(MemoryError.InvalidAllocation);
	}
	try blockFree(m.groups[group].blocks[slot], allocation.node);
	if (m.groups[group].blocks[slot].empty()) {
		m.device.closeBlock(allocation.memory);
		m.groups[group].blocks[slot] = emptyBlock();
		m.blockCount -= 1;
	}
	return Result.ok(null);
}

export function mappedRange(
	this m: MemoryAllocator,
	allocation: MemoryAllocation,
	offset: uint64,
	bytes: uint64,
): MappedRange {
	if (m.device.types[allocation.typeIndex].properties.has(MemoryProperty.HostCoherent)) {
		return { offset: 0, size: 0 };
	}
	const atom = m.device.nonCoherentAtomSize;
	const start = (allocation.offset + offset) / atom * atom;
	const end = alignUp(allocation.offset + offset + bytes, atom);
	const blockSize = m.groups[allocation.group].blocks[allocation.slot].size;
	return { offset: start, size: end >= blockSize ? WHOLE_SIZE : end - start };
}
