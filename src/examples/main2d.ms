// Void native entry for the 2D batcher demo. Window/loop only.

import { init2d, frame2d } from "./renderer2d";
import "../host/gpuWindow";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

function main(): void {
	voidRun(800, 600, init2d, frame2d);
}

main();
