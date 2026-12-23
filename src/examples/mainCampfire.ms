import { initCampfire, frameCampfire } from "./campfireScene";
import "../host/gpuWindow";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

function main(): void {
	voidRun(1280, 720, initCampfire, frameCampfire);
}

main();
