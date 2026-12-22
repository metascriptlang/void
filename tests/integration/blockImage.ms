import { fbHeight, fbWidth, gfxSetup } from "../../src/host/gpu";
import { PixelFormat, commit, endPass } from "../../src/gpu/door";
import { blockFormatOn } from "../../src/gpu/doorGpu.ms";
import { SWAPCHAIN_LAYOUT, beginScreenPass } from "../../src/gpu/target";
import { asView } from "../../src/gpu/texture";
import { ImageEntry, loadImage } from "../../src/assets/imageLoad";
import { ImageTexture, imageTexture } from "../../src/assets/imageTexture";
import { LoadState, settleLoads } from "../../src/loader/load";
import { DrawContext, linearClampSampler, withUniformCapacity } from "../../src/void3d/draw";
import { ScaledCopy, drawScaledCopy, empty, makeScreenTriangle } from "../../src/void3d/screenFx";
import {
	voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// KTX2 files loaded by URL and stretched over the screen, one a frame: a gradient whose red is
// 16 a texel to the right and green 32 a texel down, so the middle of the screen is 120, 112, 128.
// One has ZLIB levels, which a page inflates itself, and one is cut short.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const MIDDLE: int32[] = [120, 112, 128];
const FILES: { url: string; format: PixelFormat }[] = [
	{ url: "gradientBc1.ktx2", format: PixelFormat.Bc1 },
	{ url: "gradientBc1Zlib.ktx2", format: PixelFormat.Bc1 },
	{ url: "gradientEtc2.ktx2", format: PixelFormat.Etc2Rgb8 },
];
const CUT = "cut.ktx2";
let context: DrawContext | null = null;
let copy: ScaledCopy | null = null;
let triangle: uint32 = 0;
let entries: ImageEntry[] = [];
let shown: ImageTexture[] = [];
let cut: ImageEntry | null = null;
let at: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL block image: ${message}`);
	voidCaptureExit(1);
}

function init(): void {
	gfxSetup();
	if (voidCaptureBackend() == 0) { fail("no capture backend"); }
	context = DrawContext.withUniformCapacity(0);
	copy = ScaledCopy.empty();
	triangle = makeScreenTriangle();
	for (const file of FILES) {
		if (!blockFormatOn(file.format)) { console.log(`block image: ${file.url} has no format here`); continue; }
		const entry = loadImage(file.url);
		const made = imageTexture(entry);
		if (!made.ok) { fail(`${file.url}: ${made.error.toString()}`); return; }
		entries.push(entry);
		shown.push(made.value);
	}
	cut = loadImage(CUT);
}

function frame(): void {
	if (cut === null || context === null || copy === null) { unreachable; }
	const _awaited = settleLoads();
	if (cut.loadState() == LoadState.Pending || entries.some((e) => e.loadState() == LoadState.Pending)) { return; }
	if (shown.length == 0) { fail("this device has none of the formats"); return; }
	if (cut.state != LoadState.Failed || !cut.error.includes("mip level")) { fail(`${CUT}: state ${cut.state as int32}, '${cut.error}'`); return; }
	const entry = entries[at];
	if (entry.state != LoadState.Ready || entry.width != 16 || entry.blocks === null) { fail(`${entry.url}: ${entry.error}`); return; }
	beginScreenPass({ x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	drawScaledCopy(copy, shown[at].texture.asView(), context.linearClampSampler(),
		triangle, fbWidth(), fbHeight(), false, SWAPCHAIN_LAYOUT);
	endPass();
	commit();
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const rgb: int64 = voidCapturePixel(0, WIDTH / 2, HEIGHT / 2) >> 8;
	const read: int32[] = [((rgb >> 16) & 0xFF) as int32, ((rgb >> 8) & 0xFF) as int32, (rgb & 0xFF) as int32];
	for (let i = 0; i < 3; i++) {
		if (Math.abs(read[i] - MIDDLE[i]) > 16) { fail(`${entry.url} drew ${read.join(",")}, not ${MIDDLE.join(",")}`); return; }
	}
	console.log(`block image: ${entry.url} drew ${read.join(",")}`);
	at += 1;
	if (at < (shown.length as int32)) { return; }
	console.log(`PASS block image: ${entries.map((e) => e.url).join(" ")}; ${CUT} failed with '${cut.error}'`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
