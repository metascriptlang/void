import { gfxSetup } from "../../src/host/gpu";
import { doorDevice } from "../../src/gpu/doorGpu";
import {
	GPUBufferUsage, GPUMapMode, GPUTexture, GPUTextureUsage,
} from "../../src/webgpu/types";
import {
	copyExternalImageToTexture, copyTextureToBuffer, createBuffer, createCommandEncoder, createTexture,
	finish, getMappedRange, mapAsync, submit,
} from "../../src/webgpu/device";
import {
	voidCheckWatchTextures, voidCheckMakeBitmap, voidCheckBitmapState, voidCheckReadWgpu, voidCheckExit,
} from "./externalImageCopy.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const BITMAP: int32 = 7;
const LABEL = "externalImageCopy";
const EXPECTED: readonly int32[] = [255, 0, 0, 255, 0, 255, 0, 128, 200, 100, 50, 64, 10, 20, 30, 0];
let copied = false;

function init(): void {
	voidCheckWatchTextures();
	gfxSetup();
	voidCheckMakeBitmap(BITMAP);
}

function readGl(texture: GPUTexture): void {
	const device = doorDevice();
	const buffer = device.createBuffer({
		label: null, size: 512, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ, transient: false,
	});
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
		{ buffer, offset: 0, bytesPerRow: 256, rowsPerImage: 2 },
		{ width: 2, height: 2, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	buffer.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const bytes = buffer.getMappedRange(0, 0);
	let got = "";
	let same = true;
	for (let i = 0; i < 16; i++) {
		const value = bytes[(i < 8 ? 0 : 248) + i] as int32;
		got = i == 0 ? `${value}` : `${got},${value}`;
		if (value != EXPECTED[i]) { same = false; }
	}
	console.log(`${same ? "PASS" : "FAIL"} external image copy: webgl2 texels ${got}`);
	voidCheckExit(same ? 0 : 1);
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
	when (webgpu) {
		voidCheckReadWgpu(LABEL);
	} else {
		readGl(texture);
	}
}

voidRunConfigured(160, 120, 1, 0, init, frame);
