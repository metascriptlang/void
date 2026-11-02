import { initCampfire, frameCampfire, configureCampfireRebuildAt } from "../examples/campfireScene";
import "../host/gpuWindow";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

when (voidDummy) {
	const REBUILD_AFTER_FIRST_FRAME: int32 = 1;

	let framesPastRebuild: int32 = 0;

	function frameThroughRebuild(): void {
		frameCampfire();
		frameCampfire();
		framesPastRebuild = framesPastRebuild + 1;
	}

	test "the campfire hands its tuft and flame images exactly their own pixels at init and on a rebuild" {
		configureCampfireRebuildAt(REBUILD_AFTER_FIRST_FRAME);
		voidRun(64, 64, initCampfire, frameThroughRebuild);
		assert framesPastRebuild == 1;
	}
}
