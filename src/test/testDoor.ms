// The door opened with no window on the backend this build carries, and the quad its checks draw.

import { doorSetupWith, doorShutdown } from "../gpu/doorGpu.ms";
import { Compare, Face, RenderState } from "../gpu/state";

when (macos && !voidDummy && !voidVulkan && !voidGlCore) {
	import { metalSystemDevice } from "./metalDevice.h";
	@compile("./metalDevice.m");
}
when (windows && !voidDummy && !voidVulkan && !voidGlCore) {
	import { D3D12_DEBUG_LAYER, debugLayerMessages } from "./d3d12DebugLayer";
}
when (voidVulkan && !voidDummy) {
	import {
		vulkanAdapterSelect, vulkanDeviceCreate, vulkanError, vulkanInstanceCreate,
		vulkanLoaderOpen, vulkanShutdown, vulkanValidationErrors,
	} from "../webgpu/vulkan/vulkan.h";

	const VULKAN_POWER_HIGH: int32 = 2;
}

export function openTestDevice(): void {
	when (voidDummy) {
		doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
	} else when (voidVulkan) {
		if (vulkanLoaderOpen() != 0 || vulkanInstanceCreate() != 0 ||
			vulkanAdapterSelect(VULKAN_POWER_HIGH, 0) != 0 || vulkanDeviceCreate() != 0) {
			console.log(`openTestDevice: ${vulkanError() as string}`);
			unreachable;
		}
		doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
	} else when (macos && !voidGlCore) {
		doorSetupWith({
			device: metalSystemDevice(), context: null, colorFormat: "rgba8unorm", sampleCount: 1,
		});
	} else when (windows && !voidGlCore) {
		doorSetupWith({
			device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1,
			warp: true, debug: D3D12_DEBUG_LAYER,
		});
	} else {
		console.log("openTestDevice: no device opens without a window here");
		unreachable;
	}
}

export function closeTestDevice(): void {
	doorShutdown();
	when (voidVulkan && !voidDummy) {
		vulkanShutdown();
		if (vulkanValidationErrors() != 0) {
			throw new Error(
				`closeTestDevice: ${vulkanValidationErrors()} Vulkan validation errors`,
			);
		}
	}
}

// Shuts the door down and answers how many messages the D3D12 debug layer held, 0 elsewhere.
export function closeDoor(): uint64 {
	let messages: uint64 = 0;
	when (windows && !voidDummy && !voidVulkan && !voidGlCore) { messages = debugLayerMessages(); }
	doorShutdown();
	return messages;
}

export function plain(): RenderState {
	return RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
}

export function fullQuad(): Vec<float32> {
	return [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
}
