import { MemoryError } from "./error";

export const NO_NODE: uint32 = 0xFFFFFFFF;
export const DEFAULT_MAX_ALLOCATIONS: uint32 = 128 * 1024;

const NUM_TOP_BINS: int32 = 32;
const BINS_PER_LEAF: int32 = 8;
const TOP_BINS_INDEX_SHIFT: uint32 = 3;
const LEAF_BINS_INDEX_MASK: uint32 = 0x7;
const MANTISSA_BITS: uint32 = 3;
const MANTISSA_VALUE: uint32 = 8;
const MANTISSA_MASK: uint32 = 7;

struct OffsetNode {
	dataOffset: uint32;
	dataSize: uint32;
	binListPrev: uint32;
	binListNext: uint32;
	neighbourPrev: uint32;
	neighbourNext: uint32;
	used: boolean;
}

export struct OffsetAllocator {
	size: uint32;
	maxAllocations: uint32;
	freeStorage: uint32;
	usedBinsTop: uint32;
	usedBins: Vec<uint32>;
	binIndices: Vec<uint32>;
	nodes: Vec<OffsetNode>;
	freeNodes: Vec<uint32>;
	freeOffset: uint32;
}

export struct OffsetAllocation {
	offset: uint32;
	node: uint32;
}

@inline export function bit(index: uint32): uint32 { return (1 as uint32) << index; }

function bitsFrom(v: uint32, start: uint32): uint32 {
	if (start >= 32) { return 0; }
	return v & ~(bit(start) - 1);
}

function highestSetBit(v: uint32): uint32 {
	let index: uint32 = 31;
	while ((v & bit(index)) == 0) { index -= 1; }
	return index;
}

function lowestSetBit(v: uint32): uint32 {
	let index: uint32 = 0;
	while ((v & bit(index)) == 0) { index += 1; }
	return index;
}

export function toFloatRoundUp(size: uint32): uint32 {
	if (size < MANTISSA_VALUE) { return size; }
	const mantissaStartBit = highestSetBit(size) - MANTISSA_BITS;
	const exponent = mantissaStartBit + 1;
	let mantissa = (size >> mantissaStartBit) & MANTISSA_MASK;
	if ((size & (bit(mantissaStartBit) - 1)) != 0) { mantissa += 1; }
	return (exponent << MANTISSA_BITS) + mantissa;
}

export function toFloatRoundDown(size: uint32): uint32 {
	if (size < MANTISSA_VALUE) { return size; }
	const mantissaStartBit = highestSetBit(size) - MANTISSA_BITS;
	const exponent = mantissaStartBit + 1;
	const mantissa = (size >> mantissaStartBit) & MANTISSA_MASK;
	return (exponent << MANTISSA_BITS) | mantissa;
}

function freeNode(dataOffset: uint32, dataSize: uint32, binListNext: uint32): OffsetNode {
	return {
		dataOffset: dataOffset,
		dataSize: dataSize,
		binListPrev: NO_NODE,
		binListNext: binListNext,
		neighbourPrev: NO_NODE,
		neighbourNext: NO_NODE,
		used: false,
	};
}

export function emptyOffsets(): OffsetAllocator {
	return {
		size: 0,
		maxAllocations: 0,
		freeStorage: 0,
		usedBinsTop: 0,
		usedBins: [],
		binIndices: [],
		nodes: [],
		freeNodes: [],
		freeOffset: 0,
	};
}

export function sized(
	this typeof OffsetAllocator,
	size: uint32,
	maxAllocations: uint32,
): OffsetAllocator {
	let allocator = emptyOffsets();
	allocator.size = size;
	allocator.maxAllocations = maxAllocations;
	resetOffsets(allocator);
	return allocator;
}

export function resetOffsets(ref a: OffsetAllocator): void {
	a.freeStorage = 0;
	a.usedBinsTop = 0;
	a.freeOffset = a.maxAllocations - 1;
	a.usedBins = [];
	for (let i = 0; i < NUM_TOP_BINS; i++) { a.usedBins.push(0); }
	a.binIndices = [];
	for (let i = 0; i < NUM_TOP_BINS * BINS_PER_LEAF; i++) { a.binIndices.push(NO_NODE); }
	a.nodes = [];
	a.freeNodes = [];
	for (let i: uint32 = 0; i < a.maxAllocations; i++) {
		a.nodes.push(freeNode(0, 0, NO_NODE));
		a.freeNodes.push(a.maxAllocations - i - 1);
	}
	insertNodeIntoBin(a, a.size, 0);
}

function insertNodeIntoBin(ref a: OffsetAllocator, size: uint32, dataOffset: uint32): uint32 {
	const binIndex = toFloatRoundDown(size);
	const topBinIndex = binIndex >> TOP_BINS_INDEX_SHIFT;
	const leafBinIndex = binIndex & LEAF_BINS_INDEX_MASK;
	if (a.binIndices[binIndex] == NO_NODE) {
		a.usedBins[topBinIndex] |= bit(leafBinIndex);
		a.usedBinsTop |= bit(topBinIndex);
	}
	const topNodeIndex = a.binIndices[binIndex];
	const nodeIndex = a.freeNodes[a.freeOffset];
	a.freeOffset -= 1;
	a.nodes[nodeIndex] = freeNode(dataOffset, size, topNodeIndex);
	if (topNodeIndex != NO_NODE) { a.nodes[topNodeIndex].binListPrev = nodeIndex; }
	a.binIndices[binIndex] = nodeIndex;
	a.freeStorage += size;
	return nodeIndex;
}

function removeNodeFromBin(ref a: OffsetAllocator, nodeIndex: uint32): void {
	const prev = a.nodes[nodeIndex].binListPrev;
	const next = a.nodes[nodeIndex].binListNext;
	if (prev != NO_NODE) {
		a.nodes[prev].binListNext = next;
		if (next != NO_NODE) { a.nodes[next].binListPrev = prev; }
	} else {
		const binIndex = toFloatRoundDown(a.nodes[nodeIndex].dataSize);
		const topBinIndex = binIndex >> TOP_BINS_INDEX_SHIFT;
		const leafBinIndex = binIndex & LEAF_BINS_INDEX_MASK;
		a.binIndices[binIndex] = next;
		if (next != NO_NODE) { a.nodes[next].binListPrev = NO_NODE; }
		if (a.binIndices[binIndex] == NO_NODE) {
			a.usedBins[topBinIndex] &= ~bit(leafBinIndex);
			if (a.usedBins[topBinIndex] == 0) { a.usedBinsTop &= ~bit(topBinIndex); }
		}
	}
	a.freeOffset += 1;
	a.freeNodes[a.freeOffset] = nodeIndex;
	a.freeStorage -= a.nodes[nodeIndex].dataSize;
}

export function offsetAllocate(
	ref a: OffsetAllocator,
	size: uint32,
): Result<OffsetAllocation, MemoryError> {
	if (a.freeOffset == 0) { return Result.err(MemoryError.OutOfMemory); }
	const minBinIndex = toFloatRoundUp(size);
	const minTopBinIndex = minBinIndex >> TOP_BINS_INDEX_SHIFT;
	const minLeafBinIndex = minBinIndex & LEAF_BINS_INDEX_MASK;
	let topBinIndex = minTopBinIndex;
	let leafBits: uint32 = 0;
	if ((a.usedBinsTop & bit(topBinIndex)) != 0) {
		leafBits = bitsFrom(a.usedBins[topBinIndex], minLeafBinIndex);
	}
	let leafBinIndex: uint32 = 0;
	if (leafBits != 0) {
		leafBinIndex = lowestSetBit(leafBits);
	} else {
		const topBits = bitsFrom(a.usedBinsTop, minTopBinIndex + 1);
		if (topBits == 0) { return Result.err(MemoryError.OutOfMemory); }
		topBinIndex = lowestSetBit(topBits);
		leafBinIndex = lowestSetBit(a.usedBins[topBinIndex]);
	}
	const binIndex = (topBinIndex << TOP_BINS_INDEX_SHIFT) | leafBinIndex;

	const nodeIndex = a.binIndices[binIndex];
	const nodeTotalSize = a.nodes[nodeIndex].dataSize;
	const binListNext = a.nodes[nodeIndex].binListNext;
	a.nodes[nodeIndex].dataSize = size;
	a.nodes[nodeIndex].used = true;
	a.binIndices[binIndex] = binListNext;
	if (binListNext != NO_NODE) { a.nodes[binListNext].binListPrev = NO_NODE; }
	a.freeStorage -= nodeTotalSize;
	if (a.binIndices[binIndex] == NO_NODE) {
		a.usedBins[topBinIndex] &= ~bit(leafBinIndex);
		if (a.usedBins[topBinIndex] == 0) { a.usedBinsTop &= ~bit(topBinIndex); }
	}

	const remainderSize = nodeTotalSize - size;
	if (remainderSize > 0) {
		const dataOffset = a.nodes[nodeIndex].dataOffset;
		const newNodeIndex = insertNodeIntoBin(a, remainderSize, dataOffset + size);
		const neighbourNext = a.nodes[nodeIndex].neighbourNext;
		if (neighbourNext != NO_NODE) { a.nodes[neighbourNext].neighbourPrev = newNodeIndex; }
		a.nodes[newNodeIndex].neighbourPrev = nodeIndex;
		a.nodes[newNodeIndex].neighbourNext = neighbourNext;
		a.nodes[nodeIndex].neighbourNext = newNodeIndex;
	}
	return Result.ok({ offset: a.nodes[nodeIndex].dataOffset, node: nodeIndex });
}

export function offsetFree(
	ref a: OffsetAllocator,
	allocation: OffsetAllocation,
): Result<void, MemoryError> {
	const nodeIndex = allocation.node;
	if (nodeIndex >= a.maxAllocations || !a.nodes[nodeIndex].used) {
		return Result.err(MemoryError.InvalidAllocation);
	}
	let offset = a.nodes[nodeIndex].dataOffset;
	let size = a.nodes[nodeIndex].dataSize;

	const prev = a.nodes[nodeIndex].neighbourPrev;
	if (prev != NO_NODE && !a.nodes[prev].used) {
		offset = a.nodes[prev].dataOffset;
		size += a.nodes[prev].dataSize;
		removeNodeFromBin(a, prev);
		a.nodes[nodeIndex].neighbourPrev = a.nodes[prev].neighbourPrev;
	}
	const next = a.nodes[nodeIndex].neighbourNext;
	if (next != NO_NODE && !a.nodes[next].used) {
		size += a.nodes[next].dataSize;
		removeNodeFromBin(a, next);
		a.nodes[nodeIndex].neighbourNext = a.nodes[next].neighbourNext;
	}

	const neighbourPrev = a.nodes[nodeIndex].neighbourPrev;
	const neighbourNext = a.nodes[nodeIndex].neighbourNext;
	a.freeOffset += 1;
	a.freeNodes[a.freeOffset] = nodeIndex;
	const combined = insertNodeIntoBin(a, size, offset);
	if (neighbourNext != NO_NODE) {
		a.nodes[combined].neighbourNext = neighbourNext;
		a.nodes[neighbourNext].neighbourPrev = combined;
	}
	if (neighbourPrev != NO_NODE) {
		a.nodes[combined].neighbourPrev = neighbourPrev;
		a.nodes[neighbourPrev].neighbourNext = combined;
	}
	return Result.ok(null);
}

export function allocated(this a: OffsetAllocator): uint32 { return a.size - a.freeStorage; }
