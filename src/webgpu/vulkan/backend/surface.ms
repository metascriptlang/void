import * as resources from "../resources";
import { vulkanSwapchainTarget } from "../vulkan.h";
import {
	FRAMES_IN_FLIGHT,
	FrameRing,
	beginFrame,
	endFrame,
	newFrameRing,
	openFrames,
} from "../frame";
import { frameAcquireSemaphore, frameAcquired, frameUsed, queueFrameMs } from "../queue";
import { commanded } from "../status";
import { stop } from "../../types.ms";
import { natives, ran, stopOnResource } from "./device";

export struct NativeSwapchain {
	width: int32;
	height: int32;
	sampleCount: int32;
	renderView: Ptr<void> | null;
	resolveView: Ptr<void> | null;
	depthStencilView: Ptr<void> | null;
}

let ring: FrameRing = newFrameRing(0);

export function adoptSwapchain(color: uint32, depth: uint32): void {
	resources.adoptSwapchain(natives, color, depth);
}

export function screenPassBegins(): void {
	ran("getCurrentTexture", resources.screenPass(natives));
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.resolveView !== null) {
		stop("vulkan: the backend owns the multisampled canvas and resolves it into renderView; NativeSwapchain.resolveView stays null");
	}
	if (swapchain.depthStencilView !== null) {
		stop("vulkan: the backend owns the swapchain depth; NativeSwapchain.depthStencilView stays null");
	}
	if (swapchain.renderView === null) { stop("vulkan: NativeSwapchain.renderView is null"); }
	let image: uint64 = 0;
	let view: uint64 = 0;
	screenPassBegins();
	commanded(vulkanSwapchainTarget(swapchain.renderView, image, view));
	ran("getCurrentTexture", resources.acquireSwapchain(natives, swapchain.width, swapchain.height, image, view));
}

export function beginWindowFrame(): void {
	if (ring.serials.length == 0) {
		const opened = openFrames(natives, FRAMES_IN_FLIGHT);
		if (!opened.ok) { stopOnResource("the window's frame ring", opened.error); }
		ring = opened.value;
	}
	const begun = beginFrame(natives, ring);
	if (!begun.ok) { stopOnResource("the window's frame", begun.error); }
}

export function acquireSemaphore(): uint64 {
	return frameAcquireSemaphore(natives.commandQueue);
}

export function imageAcquired(): void {
	frameAcquired(natives.commandQueue);
}

// The quarter turn (VkSwapchainCreateInfoKHR.preTransform) of the canvas getCurrentTexture hands out next.
export function turnCanvas(degrees: int32): void { natives.canvasTurn = degrees; }

export function endWindowFrame(image: uint64, present: uint64): void {
	if (image != 0) { resources.presentSwapchain(natives, image); }
	const ended = endFrame(natives, ring, present);
	if (!ended.ok) { stopOnResource("the window's frame", ended.error); }
}

// Whether the open window frame has work of its own, submitted or still to submit.
export function windowFrameUsed(): boolean { return frameUsed(natives.commandQueue); }

// GPU time of the window frames finished since the last call, 0 where the device cannot tell.
export function takeWindowFrameMs(): float64 { return queueFrameMs(natives.commandQueue); }

export function dropFrames(): void { ring = newFrameRing(0); }
