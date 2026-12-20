import { gfxSetup } from "../../src/host/gpu";
import { ImageEntry, ImageLoadState, loadImage, loadState, prefetchImages, releaseImage, settleImageLoads, whenSettled } from "../../src/assets/imageLoad";
import { ImageTexture, imageTexture, release } from "../../src/assets/imageTexture";
import { voidExternalImageLive } from "../../src/webgpu/externalImage.h";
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
let prefetched: ImageEntry = new ImageEntry(IMAGE);
let missing: ImageEntry = new ImageEntry(MISSING);
let reloaded: ImageEntry = new ImageEntry(IMAGE);
let releasedByListener: ImageEntry = new ImageEntry("gone.png");
let phase = 0;
let heard = 0;
let heardFromReleased = 0;

function init(): void {
	voidCheckWatchTextures();
	voidCheckCountFetches();
	gfxSetup();
	prefetched = prefetchImages([IMAGE])[0];
	missing = loadImage(MISSING);
	prefetched.whenSettled((): void => { heard++; });
	missing.whenSettled((): void => { heard++; });
	const dropped = loadImage("never.png");
	dropped.whenSettled((): void => { heardFromReleased++; });
	dropped.releaseImage();
	releasedByListener = loadImage("gone.png");
	releasedByListener.whenSettled((): void => { releasedByListener.releaseImage(); });
	releasedByListener.whenSettled((): void => { heardFromReleased++; });
}

function fail(why: string): void {
	console.log(`FAIL image load: ${why}`);
	phase = 3;
	voidCheckExit(1);
}

function settled(entry: ImageEntry): boolean {
	return entry.loadState() != ImageLoadState.Pending;
}

function firstLoad(): void {
	const awaited = settleImageLoads();
	const settledCount = (settled(prefetched) ? 1 : 0) + (settled(missing) ? 1 : 0);
	if (heard != settledCount) { fail(`${heard} listeners ran for ${settledCount} settled entries`); return; }
	if (awaited != 0) { return; }
	phase = 1;
	if (settledCount != 2 || releasedByListener.holders != 0 || heardFromReleased != 0) {
		fail(`nothing awaited: ${settledCount} settled (want 2), ${releasedByListener.holders} holds on gone.png (want 0), ${heardFromReleased} listeners of a released entry ran (want 0)`);
		return;
	}
	if (prefetched.state != ImageLoadState.Ready) { fail(`${IMAGE} is not ready: ${prefetched.error}`); return; }
	if (prefetched.width != 2 || prefetched.height != 2) { fail(`${IMAGE} is ${prefetched.width}x${prefetched.height}`); return; }
	const again = loadImage(IMAGE);
	if (again !== prefetched) { fail("a loadImage of a prefetched URL gave another entry"); return; }
	again.releaseImage();
	if (voidCheckFetchCount(IMAGE) != 1) { fail(`${IMAGE} was fetched ${voidCheckFetchCount(IMAGE)} times`); return; }
	if (missing.state != ImageLoadState.Failed || missing.error != "HTTP 404") {
		fail(`${MISSING} is state ${missing.state as int32}, error '${missing.error}'`);
		return;
	}
	missing.releaseImage();
	const made = imageTexture(prefetched);
	if (!made.ok) { fail(`imageTexture refused a ready entry: ${made.error}`); return; }
	const bitmap = prefetched.externalImage;
	prefetched.releaseImage();
	if (voidExternalImageLive(bitmap) != 1) { fail("the prefetch's release closed a bitmap the texture holds"); return; }
	made.value.release();
	if (voidExternalImageLive(bitmap) != 0) { fail("the last release left the bitmap open"); return; }
	console.log(`PASS image load: one fetch for a prefetched URL, ${MISSING} failed with ${missing.error}, each listener ran once and a released entry's never, the last release closed the bitmap`);
	reloaded = loadImage(IMAGE);
}

function secondLoad(): void {
	if (!settled(reloaded)) { return; }
	phase = 2;
	if (reloaded === prefetched || reloaded.state != ImageLoadState.Ready) { fail("a load after the last release did not load again"); return; }
	if (voidCheckFetchCount(IMAGE) != 2) { fail(`${IMAGE} was fetched ${voidCheckFetchCount(IMAGE)} times, not twice`); return; }
	const made = imageTexture(reloaded);
	if (!made.ok) { fail(`imageTexture refused the reloaded entry: ${made.error}`); return; }
	readCopiedTexels({ id: made.value.texture.image }, "makeExternalImage");
}

function frame(): void {
	if (phase == 0) { firstLoad(); } else if (phase == 1) { secondLoad(); }
}

voidRunConfigured(160, 120, 1, 0, init, frame);
