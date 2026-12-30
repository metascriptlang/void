import { NativeSwapchain } from "../types/nativeHandles.ms";
import { slotOf, textureRecords } from "../pool.ms";
import {
	acquireSwapchain as checkSwapchain,
	adoptSwapchain as adoptChecked,
} from "../dummy/surface";
import { allocateTexels } from "./texture";

when (voidSceneKit) {
	import { voidSceneOpen } from "../scenekit/scene.h";
}

let color: uint32 = 0;
let width: int32 = 0;
let height: int32 = 0;

export function adoptSwapchain(colorTexture: uint32, depthTexture: uint32): void {
	adoptChecked(colorTexture, depthTexture);
	color = colorTexture;
	width = 0;
	height = 0;
}

export function isScreen(texture: uint32): boolean { return texture == color; }

// The screen keeps its texels from frame to frame while its size stands.
export function acquireSwapchain(swapchain: NativeSwapchain): void {
	checkSwapchain(swapchain);
	when (voidSceneKit) { voidSceneOpen(); }
	if (swapchain.width == width && swapchain.height == height) { return; }
	allocateTexels(textureRecords.slots[slotOf(color)]);
	width = swapchain.width;
	height = swapchain.height;
}
