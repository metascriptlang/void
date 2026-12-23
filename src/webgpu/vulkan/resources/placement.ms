import {
	vulkanBufferBind,
	vulkanBufferCreate,
	vulkanBufferDestroy,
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
import { bufferUsageFlags } from "../conv";
import { AdapterLimit, adapterLimit } from "../limits";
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
import { ResourceError, VULKAN_OUT_OF_MEMORY, checked, commanded } from "../status";
import { stop } from "../../types.ms";
import { VulkanResources } from "./state";

export struct PlacedBuffer {
	native: uint64;
	memory: MemoryAllocation;
}

const NO_BLOCK: OpenedBlock = { memory: 0, mapped: 0 };

function openBlock(
	typeIndex: int32,
	size: uint64,
	owner: DedicatedOwner,
	map: boolean,
): OpenedBlock {
	let memory: uint64 = 0;
	const allocated = vulkanMemoryAllocate(typeIndex, size, owner.buffer, owner.image, memory);
	if (allocated == VULKAN_OUT_OF_MEMORY) { return NO_BLOCK; }
	commanded(allocated);
	let mapped: uint64 = 0;
	if (map) {
		const mapping = vulkanMemoryMap(memory, mapped);
		if (mapping == VULKAN_OUT_OF_MEMORY) {
			vulkanMemoryFree(memory);
			return NO_BLOCK;
		}
		commanded(mapping);
	}
	return { memory: memory, mapped: mapped };
}

export function memoryDevice(): MemoryDevice {
	let device: MemoryDevice = {
		types: [],
		heapSizes: [],
		nonCoherentAtomSize: adapterLimit(AdapterLimit.NonCoherentAtomSize) as uint64,
		maxAllocationCount: adapterLimit(AdapterLimit.MemoryAllocationCount) as uint32,
		openBlock: openBlock,
		closeBlock: (memory: uint64): void => { vulkanMemoryFree(memory); },
	};
	for (let i: int32 = 0; i < vulkanMemoryTypeCount(); i++) {
		let flags: uint32 = 0;
		let heap: int32 = 0;
		commanded(vulkanMemoryType(i, flags, heap));
		device.types.push({ properties: memoryPropertiesOf(flags), heap: heap });
	}
	for (let i: int32 = 0; i < vulkanMemoryHeapCount(); i++) {
		device.heapSizes.push(vulkanMemoryHeapSize(i));
	}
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
		openBlock: (typeIndex, size, owner, map): OpenedBlock => { refuseClosed(); },
		closeBlock: (memory): void => { refuseClosed(); },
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

function allocate(
	ref r: VulkanResources,
	request: MemoryRequest,
): Result<MemoryAllocation, ResourceError> {
	const allocated = memoryAllocate(r.memory, request);
	if (allocated.ok) { return Result.ok(allocated.value); }
	return match (allocated.error) {
		MemoryError.OutOfMemory |
		MemoryError.AllocationCountExceeded |
		MemoryError.BlockAllocationFailed => Result.err(ResourceError.OutOfMemory),
		MemoryError.NoCompatibleMemory => {
			stop(
				`vulkan: no memory type in memoryTypeBits ${request.typeBits} is ` +
					request.kind.toString(),
			);
		},
		MemoryError.InvalidAllocation => {
			stop("vulkan: memoryAllocate answered InvalidAllocation");
		},
	};
}

export function freeMemory(ref r: VulkanResources, allocation: MemoryAllocation): void {
	const freed = memoryFree(r.memory, allocation);
	if (!freed.ok) {
		stop(
			`vulkan: freeing ${allocation.size} bytes at ${allocation.offset} answered ` +
				freed.error.toString(),
		);
	}
}

function place(
	ref r: VulkanResources,
	owner: DedicatedOwner,
	kind: MemoryKind,
): Result<MemoryAllocation, ResourceError> {
	const image = owner.image != 0;
	let size: uint64 = 0;
	let alignment: uint64 = 0;
	let typeBits: uint32 = 0;
	let dedication: int32 = 0;
	if (image) {
		vulkanImageRequirements(owner.image, size, alignment, typeBits, dedication);
	} else {
		vulkanBufferRequirements(owner.buffer, size, alignment, typeBits, dedication);
	}
	const placed = try allocate(r, {
		size: size,
		alignment: alignment,
		typeBits: typeBits,
		kind: kind,
		tiling: image ? Tiling.Optimal : Tiling.Linear,
		dedication: dedicationOf(dedication),
		owner: owner,
	});
	const bound = checked(image
		? vulkanImageBind(owner.image, placed.memory, placed.offset)
		: vulkanBufferBind(owner.buffer, placed.memory, placed.offset));
	if (!bound.ok) {
		freeMemory(r, placed);
		return Result.err(bound.error);
	}
	return Result.ok(placed);
}

export function newBuffer(
	ref r: VulkanResources,
	bytes: uint64,
	usage: int32,
	kind: MemoryKind,
): Result<PlacedBuffer, ResourceError> {
	let native: uint64 = 0;
	try checked(vulkanBufferCreate(bytes, bufferUsageFlags(usage), native));
	const placed = place(r, { buffer: native, image: 0 }, kind);
	if (!placed.ok) {
		vulkanBufferDestroy(native);
		return Result.err(placed.error);
	}
	return Result.ok({ native: native, memory: placed.value });
}

export function placeImage(
	ref r: VulkanResources,
	native: uint64,
	kind: MemoryKind,
): Result<MemoryAllocation, ResourceError> {
	return place(r, { buffer: 0, image: native }, kind);
}
