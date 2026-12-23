import { cachedCanvas } from "../validate.ms";
import { formatInfo } from "./conv";
import { stop } from "./stop";

export struct NativeSwapchain {
	width: int32;
	height: int32;
	sampleCount: int32;
	renderView: Ptr<void> | null;
	resolveView: Ptr<void> | null;
	depthStencilView: Ptr<void> | null;
}

let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	formatInfo(cachedCanvas().format, "NativeEnvironment.colorFormat");
	const depthFormat = cachedCanvas().depthFormat;
	if (depth != 0 && depthFormat != null) { formatInfo(depthFormat, "NativeEnvironment.depthFormat"); }
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.width <= 0 || swapchain.height <= 0) {
		stop(`the swapchain size ${swapchain.width}x${swapchain.height} is not positive`);
	}
}
