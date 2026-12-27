// A browser refuses a mouse lock asked outside a real press: the app can tell that from a lock still waiting, and
// the page hears no unhandled rejection. Web only: scripts/web3d.sh runs it.

@include("../../src/host/bridge.h");
@include("emscripten.h");
import { voidCaptureExit } from "../capture/capture.h";
import { gfxSetup } from "../../src/host/gpu";
import { lockMouse, mouseLocked, mouseLockRefused } from "../../src/host/window";

extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;
extern function emscripten_run_script(script: cstring): void;

const SCRIPTED_PRESS = "for (const name of ['mousedown', 'mouseup']) " +
	"Module.canvas.dispatchEvent(new MouseEvent(name, { clientX: 9, clientY: 9, bubbles: true }));";
let frames: int32 = 0;

function end(failure: string): void {
	console.log(failure == "" ? "PASS mouse lock refused: read once refused, not while waiting" : `FAIL mouse lock refused: ${failure}`);
	voidCaptureExit(failure == "" ? 0 : 1);
}

voidRun(64, 64, gfxSetup, (): void => {
	frames = frames + 1;
	if (frames == 1) { lockMouse(true); }
	if (frames == 5) {
		if (mouseLockRefused()) { end("said before the browser was asked"); return; }
		emscripten_run_script(SCRIPTED_PRESS);
	}
	if (frames > 5 && mouseLocked()) { end("the browser gave the lock"); return; }
	if (frames > 5 && mouseLockRefused()) {
		lockMouse(true);
		end(mouseLockRefused() ? "still said after a new lockMouse(true)" : "");
		return;
	}
	if (frames > 300) { end("never said"); }
});
