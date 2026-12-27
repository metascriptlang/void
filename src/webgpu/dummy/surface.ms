import { NativeSwapchain } from "../types/nativeHandles.ms";
import { stop } from "./stop";

let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.width <= 0 || swapchain.height <= 0) {
		stop(`the swapchain size ${swapchain.width}x${swapchain.height} is not positive`);
	}
}
