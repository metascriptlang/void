import * as backend from "./backend";
import { GPUTexture, GPUTextureFormat, GPUTextureUsage } from "../types.ms";
import { cachedCanvas } from "../validate.ms";
import { allocate, slotIndex, store, textureRecords, viewRecords } from "../pool.ms";
import { onDeviceThread, useDevice } from "./deviceThread";

export type GPUNativeSwapchain = backend.NativeSwapchain;

let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export function reserveSwapchain(): void {
	const canvas = cachedCanvas();
	const depthFormat = canvas.depthFormat;
	swapchainColor = reserveSwapchainTexture(
		canvas.format,
		(GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32),
	);
	swapchainDepth = depthFormat == null
		? 0
		: reserveSwapchainTexture(depthFormat, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	backend.adoptSwapchain(swapchainColor, swapchainDepth);
}

function reserveSwapchainTexture(format: GPUTextureFormat, usage: int32): uint32 {
	const textureId = allocate(textureRecords);
	const viewId = allocate(viewRecords);
	store(textureRecords, {
		id: textureId,
		format: format,
		usage: usage,
		sampleCount: 1,
		mipLevels: 1,
		layers: 1,
		swapchainView: viewId,
		readFrame: -1,
	});
	store(viewRecords, {
		id: viewId,
		texture: textureId,
		dimension: "2d",
		mipCount: 1,
		layerCount: 1,
		attachable: true,
		swapchain: true,
	});
	return textureId;
}

export function getCurrentTexture(swapchain: GPUNativeSwapchain): GPUTexture {
	useDevice("getCurrentTexture");
	defer backend.endUse();
	updateSwapchainTexture(swapchainColor, swapchain);
	if (swapchainDepth != 0) { updateSwapchainTexture(swapchainDepth, swapchain); }
	backend.acquireSwapchain(swapchain);
	return { id: swapchainColor };
}

function updateSwapchainTexture(id: uint32, swapchain: GPUNativeSwapchain): void {
	const t = textureRecords.slotIndex(id);
	textureRecords.slots[t].width = swapchain.width;
	textureRecords.slots[t].height = swapchain.height;
	textureRecords.slots[t].sampleCount = swapchain.sampleCount == 0 ? 1 : swapchain.sampleCount;
}

// The depth attachment the window adds to the canvas; valid after getCurrentTexture this frame.
export function getCurrentDepthTexture(): GPUTexture {
	onDeviceThread("getCurrentDepthTexture");
	return { id: swapchainDepth };
}
