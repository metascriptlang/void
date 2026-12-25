import { NO_VIEW } from "../gpu/handles";
when (voidDummy) {
	import { begin2d, drawRect, drawUiInstance, flushTargets, frameEnd, preparePipelines, setup2d } from "../void2d/draw";
	import { InstanceMode, uiInstance } from "../void2d/instance";
	import { Color, identity2d } from "../void2d/types";
	import { BlendMode } from "../gpu/state";
	import { livePipelines } from "../gpu/door";
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { askedPipelinesFinished, finishAskedPipelines, holdAskedPipelines } from "../webgpu/dummy/backend.ms";

	const WHITE: Color = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };

	function pipelinesOfFirstFrame(): int32 {
		const before = livePipelines();
		begin2d(64.0, 64.0, 1.0);
		drawRect({ x: 0.0, y: 0.0 }, { x: 8.0, y: 8.0 }, WHITE, BlendMode.Alpha);
		drawUiInstance(NO_VIEW, BlendMode.Alpha, {
			...uiInstance(InstanceMode.Box, identity2d(), 8.0, 0.0, 8.0, 8.0, WHITE),
			uvRadii: [2.0, 2.0, 2.0, 2.0],
		});
		flushTargets();
		const made = livePipelines() - before;
		frameEnd();
		return made;
	}

	test "a first frame with no rounded clip builds nothing after preparePipelines" {
		doorSetup(null, null, 2, 0, 1);
		setup2d();
		preparePipelines([BlendMode.Alpha]);
		const made = pipelinesOfFirstFrame();
		doorShutdown();
		assert made == 0;
	}

	test "preparePipelines leaves the building to a device that compiles on another thread" {
		doorSetup(null, null, 2, 0, 1);
		setup2d();
		const before = livePipelines();
		holdAskedPipelines(true);
		preparePipelines([BlendMode.Alpha]);
		const prepared = livePipelines() - before;
		finishAskedPipelines();
		const compiled = askedPipelinesFinished();
		const made = pipelinesOfFirstFrame();
		holdAskedPipelines(false);
		doorShutdown();
		assert prepared == 0;
		assert compiled;
		assert made > 0;
	}
}
