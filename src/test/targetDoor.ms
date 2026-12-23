// The door opened with no window on each backend that runs compute, for the checks and the bench that
// hold the GPU target of a particle system to the CPU's.

import { doorSetupWith } from "../gpu/doorGpu";

when (voidVulkan) {
	import { vulkanAdapterSelect, vulkanDeviceCreate, vulkanError, vulkanInstanceCreate, vulkanLoaderOpen } from "../webgpu/vulkan/vulkan.h";
} else when (windows && voidGlCore) {
	import { glWindowError, glWindowOpen } from "./glWindow.h";
} else when (macos) {
	import { metalSystemDevice } from "./metalDevice.h";
	@compile("./metalDevice.m");
}

// `warp` and `debug` are D3D12's software device and debug layer.
export function openTargetDoor(warp: boolean, debug: boolean): void {
	when (voidVulkan) {
		const HIGH_POWER: int32 = 2;
		if (vulkanLoaderOpen() != 0 || vulkanInstanceCreate() != 0 || vulkanAdapterSelect(HIGH_POWER, 0) != 0 || vulkanDeviceCreate() != 0) {
			throw new Error(`openTargetDoor: ${vulkanError() as string}`);
		}
		doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
	} else when (windows && voidGlCore) {
		if (glWindowOpen() != 1) { throw new Error(`openTargetDoor: ${glWindowError() as string}`); }
		doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
	} else when (macos) {
		doorSetupWith({ device: metalSystemDevice(), context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
	} else when (windows) {
		doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1, warp, debug });
	} else {
		throw new Error("openTargetDoor: no device opens without a window here");
	}
}
