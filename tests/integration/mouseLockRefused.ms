// A browser refuses a mouse lock asked with no press behind it, and the app hears so without a press. The page hears no
// unhandled rejection. Web only: scripts/web3d.sh runs it.

@include("../../src/host/bridge.h");
import { voidCaptureExit } from "../capture/capture.h";
import { gfxSetup } from "../../src/host/gpu";
import { lockMouse, mouseLocked, mouseLockRefused } from "../../src/host/window";

extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

let frames: int32 = 0;

function end(failure: string): void {
	console.log(failure == "" ? "PASS mouse lock refused: read once refused, not while waiting" : `FAIL mouse lock refused: ${failure}`);
	voidCaptureExit(failure == "" ? 0 : 1);
}

voidRun(64, 64, gfxSetup, (): void => {
	frames = frames + 1;
	if (frames == 1) {
		lockMouse(true);
		if (mouseLockRefused()) { end("said before the browser answered"); }
		return;
	}
	if (mouseLocked()) { end("the browser gave the lock"); return; }
	if (mouseLockRefused()) {
		lockMouse(true);
		end(mouseLockRefused() ? "still said after a new lockMouse(true)" : "");
		return;
	}
	if (frames > 300) { end("never said"); }
});
