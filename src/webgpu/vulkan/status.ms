import { vulkanError } from "./vulkan.h";
import { stop } from "../types.ms";

@passC("-I../../../deps/vulkan-headers/include");
when (linux) {
	@passL("-ldl");
}

export const VULKAN_OK: int32 = 0;
export const VULKAN_SUBOPTIMAL: int32 = 7;
export const VULKAN_OUT_OF_DATE: int32 = 8;
export const VULKAN_SURFACE_LOST: int32 = 9;
export const VULKAN_OUT_OF_MEMORY: int32 = 10;
const VULKAN_DEVICE_LOST: int32 = 11;
export const VULKAN_NOT_READY: int32 = 12;

export enum ResourceError {
	OutOfMemory,
	DeviceLost,
}

@noinline export function stopOnVulkan(): never {
	stop(`vulkan: ${vulkanError() as string}`);
}

@inline export function commanded(code: int32): void {
	if (code != VULKAN_OK) { stopOnVulkan(); }
}

export function failure(code: int32): ResourceError {
	if (code == VULKAN_OUT_OF_MEMORY) { return ResourceError.OutOfMemory; }
	if (code == VULKAN_DEVICE_LOST) { return ResourceError.DeviceLost; }
	stopOnVulkan();
}

@inline export function checked(code: int32): Result<void, ResourceError> {
	if (code != VULKAN_OK) { return Result.err(failure(code)); }
	return Result.ok(null);
}
