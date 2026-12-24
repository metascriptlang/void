import { gfxSetup } from "../../src/host/gpu";
import { setup2d } from "../../src/void2d/draw";
import { voidCaptureBackend, voidCaptureExit } from "./capture.h";

export function openCapture2d(): void {
	gfxSetup();
	setup2d();
	console.log(`BACKEND ${voidCaptureBackend()}`);
	if (voidCaptureBackend() == 0) {
		console.log("SKIP this build has no readback path");
		voidCaptureExit(3);
	}
}
