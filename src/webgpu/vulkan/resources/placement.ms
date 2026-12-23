import {
	vulkanAdapterLimit,
	vulkanBufferBind,
	vulkanBufferRequirements,
	vulkanImageBind,
	vulkanImageRequirements,
	vulkanMemoryAllocate,
	vulkanMemoryFree,
	vulkanMemoryHeapCount,
	vulkanMemoryHeapSize,
	vulkanMemoryMap,
	vulkanMemoryType,
	vulkanMemoryTypeCount,
} from "../vulkan.h";
import {
	DedicatedOwner,
	Dedication,
	MemoryAllocation,
	MemoryDevice,
	MemoryError,
	MemoryKind,
	MemoryRequest,
	OpenedBlock,
	Tiling,
	memoryAllocate,
	memoryFree,
	memoryPropertiesOf,
} from "../memory";
import { ResourceError, VULKAN_OK, VULKAN_OUT_OF_MEMORY, failure, stopOnVulkan } from "../status";
import { stop } from "../../types.ms";
import { VulkanResources } from "./state";

const LIMIT_NON_COHERENT_ATOM_SIZE: int32 = 22;
const LIMIT_MEMORY_ALLOCATION_COUNT: int32 = 23;
const NO_BLOCK: OpenedBlock = { memory: 0, mapped: 0 };

export function memoryDevice(): MemoryDevice {
	let device: MemoryDevice = {
		types: [],
		heapSizes: [],
		nonCoherentAtomSize: vulkanAdapterLimit(LIMIT_NON_COHERENT_ATOM_SIZE) as uint64,
		maxAllocationCount: vulkanAdapterLimit(LIMIT_MEMORY_ALLOCATION_COUNT) as uint32,
		openBlock: (typeIndex: int32, size: uint64, owner: DedicatedOwner, map: boolean): OpenedBlock => {
			let memory: uint64 = 0;
			const allocated = vulkanMemoryAllocate(typeIndex, size, owner.buffer, owner.image, memory);
			if (allocated == VULKAN_OUT_OF_MEMORY) { return NO_BLOCK; }
			if (allocated != VULKAN_OK) { stopOnVulkan(); }
			let mapped: uint64 = 0;
			if (map) {
				const mapping = vulkanMemoryMap(memory, mapped);
				if (mapping == VULKAN_OUT_OF_MEMORY) {
					vulkanMemoryFree(memory);
					return NO_BLOCK;
				}
				if (mapping != VULKAN_OK) { stopOnVulkan(); }
			}
			return { memory: memory, mapped: mapped };
		},
		closeBlock: (memory: uint64): void => { vulkanMemoryFree(memory); },
	};
	for (let i: int32 = 0; i < vulkanMemoryTypeCount(); i++) {
		let flags: uint32 = 0;
		let heap: int32 = 0;
		if (vulkanMemoryType(i, flags, heap) != VULKAN_OK) { stopOnVulkan(); }
		device.types.push({ properties: memoryPropertiesOf(flags), heap: heap });
	}
	for (let i: int32 = 0; i < vulkanMemoryHeapCount(); i++) { device.heapSizes.push(vulkanMemoryHeapSize(i)); }
	return device;
}

@noinline function refuseClosed(): never {
	stop("vulkan: a resource was made before requestDevice or after destroy");
}

export function closedMemory(): MemoryDevice {
	return {
		types: [],
		heapSizes: [],
		nonCoherentAtomSize: 1,
		maxAllocationCount: 0,
		openBlock: (typeIndex: int32, size: uint64, owner: DedicatedOwner, map: boolean): OpenedBlock => { refuseClosed(); },
		closeBlock: (memory: uint64): void => { refuseClosed(); },
	};
}

function dedicationOf(code: int32): Dedication {
	return match (code) {
		0 => Dedication.None,
		1 => Dedication.Preferred,
		2 => Dedication.Required,
		_ => { stop(`vulkan: a memory requirement query answered dedication ${code}`); },
	};
}

function place(ref r: VulkanResources, request: MemoryRequest): Result<MemoryAllocation, ResourceError> {
	const placed = memoryAllocate(r.memory, request);
	if (placed.ok) { return Result.ok(placed.value); }
	return match (placed.error) {
		MemoryError.OutOfMemory | MemoryError.AllocationCountExceeded | MemoryError.BlockAllocationFailed =>
			Result.err(ResourceError.OutOfMemory),
		MemoryError.NoCompatibleMemory => {
			stop(`vulkan: no memory type in memoryTypeBits ${request.typeBits} is ${request.kind.toString()}`);
		},
		MemoryError.InvalidAllocation => { stop("vulkan: memoryAllocate answered InvalidAllocation"); },
	};
}

export function freeMemory(ref r: VulkanResources, allocation: MemoryAllocation): void {
	const freed = memoryFree(r.memory, allocation);
	if (!freed.ok) {
		stop(`vulkan: freeing ${allocation.size} bytes at ${allocation.offset} answered ${freed.error.toString()}`);
	}
}

export function placeBuffer(ref r: VulkanResources, native: uint64, kind: MemoryKind): Result<MemoryAllocation, ResourceError> {
	let size: uint64 = 0;
	let alignment: uint64 = 0;
	let typeBits: uint32 = 0;
	let dedication: int32 = 0;
	vulkanBufferRequirements(native, size, alignment, typeBits, dedication);
	const placed = try place(r, {
		size: size,
		alignment: alignment,
		typeBits: typeBits,
		kind: kind,
		tiling: Tiling.Linear,
		dedication: dedicationOf(dedication),
		owner: { buffer: native, image: 0 },
	});
	const bound = vulkanBufferBind(native, placed.memory, placed.offset);
	if (bound != VULKAN_OK) {
		freeMemory(r, placed);
		return Result.err(failure(bound));
	}
	return Result.ok(placed);
}

export function placeImage(ref r: VulkanResources, native: uint64, kind: MemoryKind): Result<MemoryAllocation, ResourceError> {
	let size: uint64 = 0;
	let alignment: uint64 = 0;
	let typeBits: uint32 = 0;
	let dedication: int32 = 0;
	vulkanImageRequirements(native, size, alignment, typeBits, dedication);
	const placed = try place(r, {
		size: size,
		alignment: alignment,
		typeBits: typeBits,
		kind: kind,
		tiling: Tiling.Optimal,
		dedication: dedicationOf(dedication),
		owner: { buffer: 0, image: native },
	});
	const bound = vulkanImageBind(native, placed.memory, placed.offset);
	if (bound != VULKAN_OK) {
		freeMemory(r, placed);
		return Result.err(failure(bound));
	}
	return Result.ok(placed);
}
