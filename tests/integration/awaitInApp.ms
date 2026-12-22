// An await started from a running app resumes between two frames, with nothing else calling the loader.
//
//   msc build -d:voidDummy tests/integration/awaitInApp.ms --output=out/awaitInApp.exe
//   VOID_DUMMY_FRAMES=1000000 out/awaitInApp.exe

@include("../../src/host/bridge.h");
import { exit } from "std/process";
import { gfxSetup } from "../../src/host/gpu";
import { loadFile } from "../../src/loader/file";

extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const LONGEST_MS = 10000.0;
let started = 0.0;
let fromInit = false;

async function load(url: string): Promise<void> {
	const file = loadFile(url);
	await file.loaded;
	if (!fromInit) { fromInit = true; return; }
	console.log("PASS await in an app: loads started from init and from a frame both resumed");
	exit(0);
}

voidRun(64, 64, (): void => {
	gfxSetup();
	started = performance.now();
	const _loading = load("assets/font.ttf");
}, (): void => {
	if (fromInit && started > 0.0) {
		started = 0.0;
		const _loading = load("assets/test.png");
	}
	if (started > 0.0 && performance.now() - started > LONGEST_MS) {
		console.log("FAIL await in an app: the load started from init never resumed");
		exit(1);
	}
});
console.log("FAIL await in an app: the frames ended before both loads resumed");
exit(1);
