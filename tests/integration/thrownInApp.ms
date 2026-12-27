// An error nobody caught ends the app with its message at once, wherever the window called the app: VOID_THROW_IN
// names the call. A page goes on after an event handler or a timer that throws, as with any listener; after init or
// a frame that throws its window is closed, and a later mouse event reaches nothing.
//
//   msc build -d:voidDummy tests/integration/thrownInApp.ms --output=out/thrownInApp.exe
//   VOID_THROW_IN=init VOID_DUMMY_FRAMES=1000000 out/thrownInApp.exe

@include("../../src/host/bridge.h");
@include("../../src/host/appWindow.h");
import { env, exit } from "std/process";
import { gfxSetup } from "../../src/host/gpu";
import { onAppEvent } from "../../src/host/window";
import { endPass, commit } from "../../src/gpu/door";
import { beginScreenPass } from "../../src/gpu/target";
import { AppEventType } from "../../src/platform/appEvent";

extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;
extern function voidAppTextDeliver(eventType: int32, utf8: cstring, cursor: int32): void;

const GOES_ON_MS = 1000.0;
const where = env.get("VOID_THROW_IN");
const endsPage = where == "init" || where == "frame";
let started = 0.0;

function throwIn(place: string): void {
	if (place == where) { throw new Error(`thrown in ${place}`); }
}

function framesWentOn(passes: boolean): void {
	console.log(`${passes ? "PASS" : "FAIL"} thrown in app: frames go on after ${where}`);
	// The capture library draws through D3D12 on Windows, which a dummy window does not link.
	when (emcc) { voidCaptureExit(passes ? 0 : 3); } else { exit(passes ? 0 : 3); }
}

when (emcc) {
	import { voidCaptureExit } from "../capture/capture.h";
	@include("emscripten.h");
	extern function emscripten_run_script(script: cstring): void;
	extern function emscripten_run_script_int(script: cstring): int32;
	if (where == "timer") {
		emscripten_run_script("window.voidTimerReports = 0; " +
			"window.addEventListener('error', (e) => { " +
			"if (e.error?.message !== 'thrown in timer') return; " +
			"window.voidTimerReports += 1; e.preventDefault(); })");
	}
	function pageToldOfTimer(): boolean {
		return where != "timer" || emscripten_run_script_int("window.voidTimerReports") == 1;
	}
	if (endsPage) {
		emscripten_run_script("setTimeout(() => { " +
			"Module.canvas.dispatchEvent(new MouseEvent('mousemove', { clientX: 9, clientY: 9, bubbles: true })); " +
			"if (window.voidDone !== null) return; " +
			"console.log('PASS thrown in app: it ended'); window.voidDone = 0; }, 2000)");
	}
}

voidRun(64, 64, (): void => {
	gfxSetup();
	onAppEvent((_): void => { throwIn("event"); });
	setTimeout((): void => { throwIn("timer"); }, 0);
	throwIn("init");
}, (): void => {
	if (started == 0.0) {
		started = performance.now();
		voidAppTextDeliver(AppEventType.TextInput as int32, "a", 0);
	}
	if (performance.now() - started > GOES_ON_MS) {
		when (emcc) {
			framesWentOn(!endsPage && pageToldOfTimer());
		} else {
			framesWentOn(false);
		}
	}
	beginScreenPass({ x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	throwIn("frame");
	endPass();
	commit();
});
