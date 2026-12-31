import { NativeSwapchain } from "../types/nativeHandles.ms";
import { slotOf, textureRecords } from "../pool.ms";
import {
	acquireSwapchain as checkSwapchain,
	adoptSwapchain as adoptChecked,
} from "../dummy/surface";
import { allocateTexels, textures } from "./texture";

let color: uint32 = 0;
let width: int32 = 0;
let height: int32 = 0;

export function adoptSwapchain(colorTexture: uint32, depthTexture: uint32): void {
	adoptChecked(colorTexture, depthTexture);
	color = colorTexture;
	width = 0;
	height = 0;
}

// The screen keeps its texels from frame to frame while its size stands.
export function acquireSwapchain(swapchain: NativeSwapchain): void {
	checkSwapchain(swapchain);
	if (swapchain.width == width && swapchain.height == height) { return; }
	allocateTexels(textureRecords.slots[slotOf(color)]);
	width = swapchain.width;
	height = swapchain.height;
}

export function screenWidth(): int32 {
	return width;
}

export function screenHeight(): int32 {
	return height;
}

export function screenTexels(): Readonly<Ptr<uint8>> | null {
	if (width == 0) {
		return null;
	}
	return (textures[slotOf(color)].levels[0] as Readonly<Span<uint8>>) as Readonly<Ptr<uint8>>;
}
