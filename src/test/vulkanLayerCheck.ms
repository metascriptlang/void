// Proves the validation layer reports what webgpuVulkanCheck relies on: one planted fault of each kind of check.
import {
	vulkanAdapterSelect,
	vulkanBufferBind,
	vulkanBufferCreate,
	vulkanBufferDestroy,
	vulkanBufferRequirements,
	vulkanCommandPoolCreate,
	vulkanCommandPoolDestroy,
	vulkanCommandsAllocate,
	vulkanCommandsBegin,
	vulkanCommandsEnd,
	vulkanCopyBuffer,
	vulkanDeviceCreate,
	vulkanInstanceCreate,
	vulkanLoaderOpen,
	vulkanMemoryAllocate,
	vulkanMemoryFree,
	vulkanRecordInto,
	vulkanShutdown,
	vulkanValidationErrors,
} from "../webgpu/vulkan/vulkan.h";

@passC("-I../../deps/vulkan-headers/include");

const POWER_HIGH: int32 = 2;
const BYTES: uint64 = 256;
const COPY_BOTH_WAYS: uint32 = 3;

function errorsOf(fault: () => void): int32 {
	const before = vulkanValidationErrors();
	fault();
	return vulkanValidationErrors() - before;
}

function firstType(bits: uint32): int32 {
	let type: int32 = 0;
	while ((bits & ((1 as uint32) << (type as uint32))) == 0) { type++; }
	return type;
}

test "the layer reports a planted usage fault and a planted synchronization hazard" {
	assert vulkanLoaderOpen() == 0 && vulkanInstanceCreate() == 0;
	assert vulkanAdapterSelect(POWER_HIGH, 0) == 0 && vulkanDeviceCreate() == 0;
	let buffer: uint64 = 0;
	let memory: uint64 = 0;
	let size: uint64 = 0;
	let alignment: uint64 = 0;
	let types: uint32 = 0;
	let dedication: int32 = 0;
	let pool: uint64 = 0;
	let commands: uint64 = 0;
	assert vulkanBufferCreate(BYTES * 2, COPY_BOTH_WAYS, buffer) == 0;
	vulkanBufferRequirements(buffer, size, alignment, types, dedication);
	assert vulkanMemoryAllocate(firstType(types), size, 0, 0, memory) == 0 && vulkanBufferBind(buffer, memory, 0) == 0;
	assert vulkanCommandPoolCreate(pool) == 0 && vulkanCommandsAllocate(pool, commands) == 0;
	assert vulkanCommandsBegin(commands) == 0;
	vulkanRecordInto(commands, 0);
	const usage = errorsOf((): void => { const _pastTheEnd = vulkanCopyBuffer(buffer, 0, buffer, BYTES * 2, BYTES); });
	const hazard = errorsOf((): void => {
		const _first = vulkanCopyBuffer(buffer, 0, buffer, BYTES, BYTES);
		const _second = vulkanCopyBuffer(buffer, 0, buffer, BYTES, BYTES);
	});
	assert vulkanCommandsEnd(commands) == 0;
	vulkanRecordInto(0, 0);
	vulkanCommandPoolDestroy(pool);
	vulkanBufferDestroy(buffer);
	vulkanMemoryFree(memory);
	vulkanShutdown();
	assert usage > 0;
	assert hazard > 0;
}
