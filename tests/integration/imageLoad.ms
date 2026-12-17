import { gfxSetup } from "../../src/host/gpu";
import { doorDevice } from "../../src/gpu/doorGpu";
import { GPUTextureUsage } from "../../src/webgpu/types";
import { copyExternalImageToTexture, createTexture } from "../../src/webgpu/device";
import { ImageEntry, ImageLoadState, loadImage, loadState, prefetchImages } from "../../src/assets/imageLoad";
import { voidCheckWatchTextures, voidCheckExit } from "./externalImageCopy.h";
import { voidCheckCountFetches, voidCheckFetchCount } from "./imageLoad.h";
import { readCopiedTexels } from "./externalImageRead";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const IMAGE = "alpha2x2.png";
const MISSING = "missing.png";
const LABEL = "imageLoad";
let missing: ImageEntry = new ImageEntry(MISSING);
let finished = false;

function init(): void {
	voidCheckWatchTextures();
	voidCheckCountFetches();
	gfxSetup();
	prefetchImages([IMAGE]);
	missing = loadImage(MISSING);
}

function fail(why: string): void {
	console.log(`FAIL image load: ${why}`);
	voidCheckExit(1);
}

function frame(): void {
	if (finished) { return; }
	const image = loadImage(IMAGE);
	if (image.loadState() == ImageLoadState.Pending || missing.loadState() == ImageLoadState.Pending) { return; }
	finished = true;
	if (image.state != ImageLoadState.Ready) { fail(`${IMAGE} is not ready: ${image.error}`); return; }
	if (image.width != 2 || image.height != 2) { fail(`${IMAGE} is ${image.width}x${image.height}`); return; }
	if (loadImage(IMAGE) !== image) { fail("a second loadImage gave another entry"); return; }
	if (voidCheckFetchCount(IMAGE) != 1) { fail(`${IMAGE} was fetched ${voidCheckFetchCount(IMAGE)} times`); return; }
	if (missing.state != ImageLoadState.Failed || missing.error != "HTTP 404") {
		fail(`${MISSING} is state ${missing.state as int32}, error '${missing.error}'`);
		return;
	}
	console.log(`PASS image load: one fetch for a prefetched URL, ${MISSING} failed with ${missing.error}`);
	const device = doorDevice();
	const texture = device.createTexture({
		label: LABEL,
		size: { width: 2, height: 2, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING,
		sampleCount: 1, dimension: null, mipLevelCount: 1, textureBindingViewDimension: null,
	});
	device.queue.copyExternalImageToTexture(
		{ id: image.externalImage }, { texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
		{ width: 2, height: 2, depthOrArrayLayers: 1 },
	);
	readCopiedTexels(texture, LABEL);
}

voidRunConfigured(160, 120, 1, 0, init, frame);
