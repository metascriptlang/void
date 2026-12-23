import { vulkanAdapterIsCpu, vulkanAdapterName, vulkanDeviceReady } from "../vulkan.h";
import { commanded } from "../status";
import { giveUpPipelines } from "../warmPipelines";
import { GPUAdapterInfo, GPUDevice, GPUTextureFormat, stop } from "../../types.ms";
import { closePrograms, closeStores, openStores } from "./device";
import { closePipelineCache, openPipelineCache } from "./pipeline";
import { retireQuerySets } from "./query";
import { dropFrames } from "./surface";

export const BACKEND = "vulkan";

export struct NativeEnvironment {
	device: Ptr<void> | null;
	context: Ptr<void> | null;
	colorFormat: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
}

export function beginUse(): void {}

export function endUse(): void {}

let deviceName: string = "";

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device !== null || environment.context !== null) {
		stop("vulkan: requestDevice adopts the device vulkanDeviceCreate opened; NativeEnvironment.device and .context stay null");
	}
	commanded(vulkanDeviceReady());
	deviceName = vulkanAdapterName() as string;
	openStores();
	openPipelineCache();
	return { id: 1, queue: { id: 1 } };
}

export function shutdown(): void {
	giveUpPipelines();
	deviceName = "";
	closePipelineCache();
	closePrograms();
	retireQuerySets();
	dropFrames();
	closeStores();
}

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "vulkan", originTopLeft: true, device: deviceName,
		isFallbackAdapter: vulkanAdapterIsCpu() == 1,
	};
}
