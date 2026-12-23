import "../host/gpuWindow";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

when (voidDummy) {
	import { begin2d, drawRect, end2d, flushTargets, setup2d } from "../void2d/draw";
	import { BlendMode } from "../gpu/state";
	import { beginScreenPassWith, commit, endPass } from "../gpu/door";
	import { gfxSetup } from "../host/gpu";
	import { DOOR_STAT_DRAWS, doorFrameStat } from "../gpu/doorGpu.ms";

	extern function voidDummyNoImage(on: int32): void;

	function drawnInOneFrame(): int64 {
		begin2d(64.0, 64.0, 1.0);
		drawRect({ x: 0.0, y: 0.0 }, { x: 8.0, y: 8.0 }, { r: 1.0, g: 1.0, b: 1.0, a: 1.0 }, BlendMode.Alpha);
		flushTargets();
		beginScreenPassWith(0.0, 0.0, 0.0, 1.0);
		end2d();
		endPass();
		commit();
		return doorFrameStat(DOOR_STAT_DRAWS);
	}

	test "a frame the screen has no image for draws nothing, and the next one draws" {
		let without: int64 = -1;
		let after: int64 = -1;
		voidRun(64, 64, (): void => {
			gfxSetup();
			setup2d();
		}, (): void => {
			voidDummyNoImage(1);
			without = drawnInOneFrame();
			voidDummyNoImage(0);
			after = drawnInOneFrame();
		});
		assert without == 0;
		assert after > 0;
	}
}
