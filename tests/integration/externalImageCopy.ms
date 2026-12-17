import { gfxSetup } from "../../src/host/gpu";
import { doorDevice } from "../../src/gpu/doorGpu";
import { GPUTextureUsage } from "../../src/webgpu/types";
import { copyExternalImageToTexture, createTexture } from "../../src/webgpu/device";
import {
	voidCheckWatchTextures, voidCheckMakeBitmap, voidCheckBitmapState, voidCheckExit,
} from "./externalImageCopy.h";
import { readCopiedTexels } from "./externalImageRead";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const BITMAP: int32 = 7;
const LABEL = "externalImageCopy";
let copied = false;

function init(): void {
	voidCheckWatchTextures();
	gfxSetup();
	voidCheckMakeBitmap(BITMAP);
}

function frame(): void {
	if (copied) { return; }
	const state = voidCheckBitmapState(BITMAP);
	if (state == 0) { return; }
	copied = true;
	if (state != 1) { voidCheckExit(1); return; }
	const device = doorDevice();
	const texture = device.createTexture({
		label: LABEL,
		size: { width: 2, height: 2, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING,
		sampleCount: 1, dimension: null, mipLevelCount: 1, textureBindingViewDimension: null,
	});
	device.queue.copyExternalImageToTexture(
		{ id: BITMAP }, { texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
		{ width: 2, height: 2, depthOrArrayLayers: 1 },
	);
	readCopiedTexels(texture, LABEL);
}

voidRunConfigured(160, 120, 1, 0, init, frame);
