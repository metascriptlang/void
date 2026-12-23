import { gfxSetup } from "../../src/host/gpu";
import { ImageEntry, imageCache, loadImage, prefetchImages, releaseImage } from "../../src/assets/imageLoad";
import { LoadState, settleLoads, whenSettled } from "../../src/loader/load";
import { Buffer } from "std/core/buffer";
import { createObjectURL, loadFile, releaseFile, revokeObjectURL } from "../../src/loader/file";
import { ImageTexture, imageTexture, release } from "../../src/assets/imageTexture";
import { asView } from "../../src/gpu/texture";
import { voidExternalImageLive } from "../../src/webgpu/externalImage.h";
import { voidCheckWatchTextures, voidCheckExit } from "./externalImageCopy.h";
import { voidCheckCountFetches, voidCheckFetchCount } from "./imageLoad.h";
import { readCopiedTexels } from "./externalImageRead";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// The same file as IMAGE, spelled out.
const SPELLED = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAGUlEQVR4nGP4z8DwHwgbGE6kGDlwicgxAAA77wVY8GzMKgAAAABJRU5ErkJggg==";
const IMAGE = "alpha2x2.png";
const MISSING = "missing.png";
let prefetched: ImageEntry = new ImageEntry(IMAGE);
let missing: ImageEntry = new ImageEntry(MISSING);
let reloaded: ImageEntry = new ImageEntry(IMAGE);
let releasedByListener: ImageEntry = new ImageEntry("gone.png");
let pendingTexture: ImageTexture | null = null;
let spelled: ImageEntry = new ImageEntry(SPELLED);
// The same file again, as bytes the app holds.
let blobbed: ImageEntry = new ImageEntry("blob:");
let halved: ImageEntry = new ImageEntry(SPELLED);
// 16 by 4.
const WIDE = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAECAYAAACHtL/sAAAAE0lEQVR42mM4kWL0nxLMMPQNAADFmJdBRisMdwAAAABJRU5ErkJggg==";
let covering: ImageEntry = new ImageEntry(WIDE);
let phase = 0;
let heard = 0;
let rawBytes: int32 = 0;
let rawIsPng = false;
let heardFromReleased = 0;

function init(): void {
	voidCheckWatchTextures();
	voidCheckCountFetches();
	gfxSetup();
	imageCache().limitIdle(0);
	prefetched = prefetchImages([IMAGE])[0];
	missing = loadImage(MISSING);
	spelled = loadImage(SPELLED);
	blobbed = loadImage(createObjectURL(Buffer.fromString(SPELLED.substring(SPELLED.indexOf(",") + 1), "base64")));
	halved = loadImage(SPELLED + "#halved", { maxWidth: 1 });
	covering = loadImage(WIDE, { maxWidth: 4, maxHeight: 2, fit: "cover" });
	prefetched.whenSettled((): void => { heard++; });
	missing.whenSettled((): void => { heard++; });
	const raw = loadFile(IMAGE);
	raw.whenSettled((): void => {
		const bytes = raw.bytes();
		rawBytes = bytes.length as int32;
		rawIsPng = bytes[1] == (0x50 as uint8) && bytes[2] == (0x4E as uint8);
		releaseFile(raw);
	});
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
	return entry.loadState() != LoadState.Pending;
}

function firstLoad(): void {
	const awaited = settleLoads();
	const settledCount = (settled(prefetched) ? 1 : 0) + (settled(missing) ? 1 : 0);
	if (heard != settledCount) { fail(`${heard} listeners ran for ${settledCount} settled entries`); return; }
	if (awaited != 0 || !settled(spelled) || !settled(blobbed) || !settled(halved) || !settled(covering)) { return; }
	phase = 1;
	if (settledCount != 2 || releasedByListener.holders != 0 || heardFromReleased != 0) {
		fail(`nothing awaited: ${settledCount} settled (want 2), ${releasedByListener.holders} holds on gone.png (want 0), ${heardFromReleased} listeners of a released entry ran (want 0)`);
		return;
	}
	if (prefetched.state != LoadState.Ready) { fail(`${IMAGE} is not ready: ${prefetched.error}`); return; }
	if (!blobbed.url.startsWith("blob:")) { fail(`createObjectURL gave ${blobbed.url}`); return; }
	revokeObjectURL(blobbed.url);
	for (const entry of [spelled, blobbed]) {
		if (entry.state != LoadState.Ready || entry.width != 2) { fail(`${entry.url.substring(0, 40)} is state ${entry.state as int32}, width ${entry.width}: ${entry.error}`); return; }
		entry.releaseImage();
	}
	if (halved.state != LoadState.Ready || halved.width != 1 || halved.height != 1) {
		fail(`asked for one pixel across, it came as ${halved.width}x${halved.height}: ${halved.error}`);
		return;
	}
	halved.releaseImage();
	if (covering.state != LoadState.Ready || covering.width != 8 || covering.height != 2) {
		fail(`asked to cover 4x2, 16x4 came as ${covering.width}x${covering.height}: ${covering.error}`);
		return;
	}
	covering.releaseImage();
	if (!rawIsPng) { fail(`loadFile gave ${rawBytes} bytes of ${IMAGE}, which are not its PNG`); return; }
	if (prefetched.width != 2 || prefetched.height != 2) { fail(`${IMAGE} is ${prefetched.width}x${prefetched.height}`); return; }
	const again = loadImage(IMAGE);
	if (again !== prefetched) { fail("a loadImage of a prefetched URL gave another entry"); return; }
	again.releaseImage();
	if (voidCheckFetchCount(IMAGE) != 1) { fail(`${IMAGE} was fetched ${voidCheckFetchCount(IMAGE)} times`); return; }
	if (missing.state != LoadState.Failed || missing.error != "HTTP 404") {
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
	console.log(`PASS image load: one fetch for a prefetched URL, a blob: URL of the app's bytes decoded, ${MISSING} failed with ${missing.error}, each listener ran once and a released entry's never, the last release closed the bitmap`);
	reloaded = loadImage(IMAGE);
	const early = imageTexture(reloaded);
	if (!early.ok || reloaded.state != LoadState.Pending || early.value.texture.width != 1) { fail("a pending image gave no clear texture"); return; }
	const _clear = early.value.texture.asView();
	pendingTexture = early.value;
}

function secondLoad(): void {
	const _waiting = settleLoads();
	if (!settled(reloaded)) { return; }
	phase = 2;
	if (reloaded === prefetched || reloaded.state != LoadState.Ready) { fail("a load after the last release did not load again"); return; }
	if (voidCheckFetchCount(IMAGE) != 2) { fail(`${IMAGE} was fetched ${voidCheckFetchCount(IMAGE)} times, not twice`); return; }
	const texture = pendingTexture!.texture;
	if (texture.width != 2 || texture.height != 2) { fail(`a texture made while ${IMAGE} loaded is ${texture.width}x${texture.height} after it`); return; }
	const _view = texture.asView();
	readCopiedTexels({ id: texture.image }, "makeExternalImage");
}

function frame(): void {
	if (phase == 0) { firstLoad(); } else if (phase == 1) { secondLoad(); }
}

voidRunConfigured(160, 120, 1, 0, init, frame);
