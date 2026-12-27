// A window has a depth buffer of its own only when the app asks for one (VOID_SCREEN_DEPTH=1), as an embedded view
// and a page have: 16 bytes a pixel at 4 samples. A GL window is the exception, since its pixel format is chosen
// before the app runs.
import { gfxSetup, setScreenDepth } from "../../src/host/gpu";
import { doorDevice } from "../../src/gpu/doorGpu";
import { getCanvasConfiguration } from "../../src/webgpu/device";
import { commit, endPass } from "../../src/gpu/door";
import { beginScreenPass } from "../../src/gpu/target";
import { voidCaptureEnvInt, voidCaptureExit } from "../capture/capture.h";
@include("../../src/host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const FRAMES: int32 = 3;
const asked: boolean = voidCaptureEnvInt("VOID_SCREEN_DEPTH", 0) != 0;
let drawn: int32 = 0;

function init(): void {
	if (asked) { setScreenDepth(true); }
	gfxSetup();
}

function frame(): void {
	beginScreenPass({ x: 0.0, y: 0.5, z: 0.0, w: 1.0 });
	endPass();
	commit();
	drawn = drawn + 1;
	if (drawn < FRAMES) { return; }
	const has = doorDevice().getCanvasConfiguration().depthFormat != null;
	console.log(`${has == asked ? "PASS" : "FAIL"} window depth: asked ${asked}, has ${has}`);
	voidCaptureExit(has == asked ? 0 : 1);
}

voidRun(64, 64, init, frame);
