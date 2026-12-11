// void2d's frame end is noticed missing when the device submits a frame void2d never ended,
// not by how many brackets a frame opens: one frame may paint many scenes (neon's world labels).

when (voidDummy) {
	import { doorSetup, doorShutdown, doorSubmitFrame } from "../gpu/doorGpu.ms";
	import { void2dFrameBegin, void2dFrameEnd, void2dFrameEndMissed } from "../void2d/batcher";

	test "many brackets in one frame are no missed end; a submit with the frame still open is" {
		doorSetup(null, null, 2, 5, 1);
		for (let i = 0; i < 40; i++) { void2dFrameBegin(); }
		assert !void2dFrameEndMissed();
		doorSubmitFrame();
		void2dFrameEnd();
		void2dFrameBegin();
		assert !void2dFrameEndMissed();
		doorSubmitFrame();
		void2dFrameBegin();
		assert void2dFrameEndMissed();
		void2dFrameEnd();
		doorShutdown();
	}
}
